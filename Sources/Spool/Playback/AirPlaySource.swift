import AVFoundation
import Libavcodec
import Libavformat
import Libavutil

/// Only a local movie goes into AVPlayer. A remux belongs to this playback session,
/// never the library. Releasing the last reference also cleans up a cancelled copy.
final class AirPlaySource: Sendable {
    let url: URL
    private let temporaryDirectory: URL?
    var isRemuxed: Bool { temporaryDirectory != nil }

    private init(url: URL, temporaryDirectory: URL? = nil) {
        self.url = url
        self.temporaryDirectory = temporaryDirectory
    }

    deinit {
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
    }

    static let unsupported = SpoolError("This video can’t play over AirPlay. You can still use Screen Mirroring in Control Center.")

    static func prepare(_ file: URL, progress: @Sendable (Double) -> Void) async throws -> AirPlaySource {
        try Task.checkCancellation()
        guard file.isFileURL, !file.path.utf8.contains(0), file.lastPathComponent.isVideo,
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size > 0 else {
            throw SpoolError("Spool can’t read this video. Check that the file is still on your Mac.")
        }
        guard file.pathExtension.lowercased() == "mkv" else { return AirPlaySource(url: file) }

        let temp = FileManager.default.temporaryDirectory
        if let space = try? temp.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           space - 64 * 1024 * 1024 < size {
            throw SpoolError("AirPlay needs room for a temporary copy. Free up \(Format.bytes(Int64(size))) on this Mac.")
        }
        let directory = temp.appendingPathComponent("Spool-AirPlay-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let copy = AirPlaySource(url: directory.appendingPathComponent("Video.mp4"), temporaryDirectory: directory)
        try MatroskaRemux.copy(file, to: copy.url, size: size, progress: progress)
        try Task.checkCancellation()
        return copy
    }

    func asset() -> AVURLAsset {
        AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
    }
}

/// Copy compressed streams into an MP4 container using the libraries already linked
/// by MPVKit. No process, server, shell command or additional codec download.
private enum MatroskaRemux {
    private static let writeError = SpoolError("Couldn’t prepare this video for AirPlay. Check the free space on this Mac.")
    private static let audio = [
        AV_CODEC_ID_AAC, AV_CODEC_ID_AC3, AV_CODEC_ID_EAC3, AV_CODEC_ID_MP3, AV_CODEC_ID_ALAC
    ]

    static func copy(_ file: URL, to output: URL, size: Int, progress: @Sendable (Double) -> Void) throws {
        var input: UnsafeMutablePointer<AVFormatContext>?
        var options: OpaquePointer?
        defer { av_dict_free(&options); avformat_close_input(&input) }
        av_dict_set(&options, "protocol_whitelist", "file", 0)
        av_dict_set(&options, "max_streams", "512", 0)
        guard let matroska = av_find_input_format("matroska"),
              avformat_open_input(&input, file.path, matroska, &options) >= 0,
              let source = input, avformat_find_stream_info(source, nil) >= 0 else { throw AirPlaySource.unsupported }

        var muxer: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_alloc_output_context2(&muxer, nil, "mp4", output.path) >= 0, let target = muxer else {
            throw writeError
        }
        defer { avformat_free_context(target) }
        let video = av_find_best_stream(source, AVMEDIA_TYPE_VIDEO, -1, -1, nil, 0)
        guard video >= 0 else { throw AirPlaySource.unsupported }
        var hasAudio = false, copiedAudio = false
        var streams = [Int32: UnsafeMutablePointer<AVStream>]()
        var subtitles = [Int32: AirPlayTextTrack]()
        for index in 0..<Int(source.pointee.nb_streams) {
            guard let stream = source.pointee.streams[index], let codec = stream.pointee.codecpar else { continue }
            let id = codec.pointee.codec_id
            if stream.pointee.index == video {
                guard id == AV_CODEC_ID_H264 || id == AV_CODEC_ID_HEVC else { throw AirPlaySource.unsupported }
            } else if codec.pointee.codec_type == AVMEDIA_TYPE_AUDIO {
                hasAudio = true
                guard audio.contains(id) else { continue }
                copiedAudio = true
            } else if codec.pointee.codec_type == AVMEDIA_TYPE_SUBTITLE, let text = AirPlayTextTrack(stream) {
                subtitles[stream.pointee.index] = text
            } else { continue }
            guard let copy = avformat_new_stream(target, nil) else { throw writeError }
            if let text = subtitles[stream.pointee.index] {
                guard text.configure(copy) else { throw writeError }
            } else {
                guard avcodec_parameters_copy(copy.pointee.codecpar, codec) >= 0 else { throw writeError }
            }
            // HEVC in a QuickTime-compatible sample entry uses the FourCC "hvc1".
            copy.pointee.codecpar.pointee.codec_tag = id == AV_CODEC_ID_HEVC ? 0x31637668 : 0
            copy.pointee.time_base = stream.pointee.time_base
            copy.pointee.avg_frame_rate = stream.pointee.avg_frame_rate
            copy.pointee.disposition = stream.pointee.disposition & AV_DISPOSITION_DEFAULT
            if let language = av_dict_get(stream.pointee.metadata, "language", nil, 0) {
                av_dict_set(&copy.pointee.metadata, "language", language.pointee.value, 0)
            }
            streams[stream.pointee.index] = copy
        }
        guard streams[video] != nil, !hasAudio || copiedAudio else { throw AirPlaySource.unsupported }
        try Task.checkCancellation()
        guard avio_open(&target.pointee.pb, output.path, AVIO_FLAG_WRITE) >= 0 else { throw writeError }
        defer { if target.pointee.pb != nil { avio_closep(&target.pointee.pb) } }
        guard avformat_write_header(target, nil) >= 0 else { throw AirPlaySource.unsupported }

        var buffer = av_packet_alloc()
        defer { av_packet_free(&buffer) }
        guard let packet = buffer else { throw writeError }
        var lastPercent = -1
        var previousDecodeTime: Int64?
        while true {
            try Task.checkCancellation()
            let result = av_read_frame(source, packet)
            if result < 0 {
                // AVERROR_EOF is a C function-like macro unavailable to Swift.
                guard result == -541478725 else { throw AirPlaySource.unsupported }
                break
            }
            defer { av_packet_unref(packet) }
            let index = packet.pointee.stream_index
            guard let out = streams[index], let original = source.pointee.streams[Int(index)] else { continue }
            if let text = subtitles[index], !text.convert(packet) { continue }
            // Matroska often omits the initial decode timestamps for reordered frames.
            // Preserve presentation times, backing up by the decoder's frame delay.
            if index == video {
                if packet.pointee.dts == Int64.min {
                    let delay = Int64(max(0, original.pointee.codecpar.pointee.video_delay))
                    let step = max(1, packet.pointee.duration)
                    guard packet.pointee.pts != Int64.min, step < Int64(Int32.max) else { throw AirPlaySource.unsupported }
                    let (time, overflow) = previousDecodeTime.map { $0.addingReportingOverflow(step) }
                        ?? packet.pointee.pts.subtractingReportingOverflow(delay * step)
                    guard !overflow else { throw AirPlaySource.unsupported }
                    packet.pointee.dts = time
                }
                previousDecodeTime = packet.pointee.dts
            }
            av_packet_rescale_ts(packet, original.pointee.time_base, out.pointee.time_base)
            let percent = Int(min(99, Double(max(0, packet.pointee.pos)) / Double(size) * 100))
            if percent > lastPercent {
                lastPercent = percent
                progress(Double(percent) / 100)
            }
            packet.pointee.stream_index = out.pointee.index
            packet.pointee.pos = -1
            guard av_interleaved_write_frame(target, packet) >= 0 else { throw writeError }
        }
        guard av_write_trailer(target) >= 0, avio_closep(&target.pointee.pb) >= 0 else { throw writeError }
    }
}
