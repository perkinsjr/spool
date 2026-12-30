import Libavcodec
import Libavformat
import Libavutil

/// Convert embedded text cues to selectable MP4 timed text. Bitmap subtitles
/// stay local. A malformed or oversized cue must not interrupt the video.
final class AirPlayTextTrack {
    private var decoder: UnsafeMutablePointer<AVCodecContext>?
    private var encoder: UnsafeMutablePointer<AVCodecContext>?
    private var lastTimestamp = Int64.min

    init?(_ stream: UnsafeMutablePointer<AVStream>) {
        let id = stream.pointee.codecpar.pointee.codec_id
        guard [AV_CODEC_ID_SUBRIP, AV_CODEC_ID_SRT, AV_CODEC_ID_ASS, AV_CODEC_ID_SSA, AV_CODEC_ID_WEBVTT].contains(id),
              let source = avcodec_find_decoder(id),
              let target = avcodec_find_encoder(AV_CODEC_ID_MOV_TEXT) else { return nil }
        decoder = avcodec_alloc_context3(source)
        encoder = avcodec_alloc_context3(target)
        guard let decoder, let encoder,
              avcodec_parameters_to_context(decoder, stream.pointee.codecpar) >= 0 else { return nil }
        decoder.pointee.pkt_timebase = stream.pointee.time_base
        guard avcodec_open2(decoder, source, nil) >= 0 else { return nil }

        // Both contexts own their header. The timed text encoder needs a
        // null-terminated copy of the decoder's subtitle styles.
        let size = Int(decoder.pointee.subtitle_header_size)
        guard size > 0, size <= 1_048_576, let header = decoder.pointee.subtitle_header,
              let copy = av_mallocz(size + 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        copy.update(from: header, count: size)
        encoder.pointee.subtitle_header = copy
        encoder.pointee.subtitle_header_size = Int32(size)
        encoder.pointee.time_base = stream.pointee.time_base
        guard avcodec_open2(encoder, target, nil) >= 0 else { return nil }
    }

    deinit {
        avcodec_free_context(&decoder)
        avcodec_free_context(&encoder)
    }

    func configure(_ stream: UnsafeMutablePointer<AVStream>) -> Bool {
        avcodec_parameters_from_context(stream.pointee.codecpar, encoder) >= 0
    }

    func convert(_ packet: UnsafeMutablePointer<AVPacket>) -> Bool {
        // MP4 timed text uses a 16-bit text length. Keep the demuxer's timing
        // and stream ID, replacing only the contents of this packet.
        let capacity = Int32(UInt16.max)
        guard packet.pointee.pts > lastTimestamp, packet.pointee.duration > 0,
              packet.pointee.size > 0, packet.pointee.size <= capacity else { return false }
        var cue = AVSubtitle()
        var gotCue: Int32 = 0
        defer { if gotCue != 0 { avsubtitle_free(&cue) } }
        guard avcodec_decode_subtitle2(decoder, &cue, &gotCue, packet) >= 0, gotCue != 0,
              av_packet_make_writable(packet) >= 0,
              av_grow_packet(packet, capacity - packet.pointee.size) >= 0 else { return false }
        let length = avcodec_encode_subtitle(encoder, packet.pointee.data, capacity, &cue)
        guard length > 0, length <= capacity else { return false }
        av_shrink_packet(packet, length)
        lastTimestamp = packet.pointee.pts
        return true
    }
}
