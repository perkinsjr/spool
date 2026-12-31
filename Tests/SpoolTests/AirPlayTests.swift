import AVFoundation
import Libavcodec
import Libavformat
import Testing
@testable import Spool

@MainActor @Suite struct AirPlayTests {
    @Test func repairsOnlyCompleteVersionZeroHEVCRecords() {
        func normalized(_ input: [UInt8]) -> [UInt8] {
            var copy = input
            copy.withUnsafeMutableBufferPointer { AirPlaySource.normalizeLegacyHEVC($0) }
            return copy
        }
        // A Main 10 configuration with three length-prefixed parameter sets.
        var legacy: [UInt8] = [
            0, 0x22, 0x20, 0, 0, 0, 0x90, 0, 0, 0, 0, 0, 120,
            0xf0, 0, 0xfc, 0xfd, 0xfa, 0xfa, 0, 0, 0x0f, 3
        ]
        for type: UInt8 in [32, 33, 34] {
            legacy += [type | 0x80, 0, 1, 0, 3, type << 1, 1, 0x80]
        }
        var standard = legacy
        standard[0] = 1
        #expect(normalized(legacy) == standard)
        #expect(normalized(standard) == standard)
        for length in legacy.indices {
            let partial = Array(legacy.prefix(length))
            #expect(normalized(partial) == partial)
        }
        for (offset, value) in [(0, 2), (13, 0), (21, 2), (22, 2), (25, 0xff), (26, 0xff), (28, 0), (29, 0)] {
            var invalid = legacy
            invalid[offset] = UInt8(value)
            #expect(normalized(invalid) == invalid)
        }
        var missingPPS = Array(legacy.dropLast(8))
        missingPPS[22] = 2
        #expect(normalized(missingPPS) == missingPPS)
        var annexB = legacy
        annexB.replaceSubrange(0..<4, with: [0, 0, 0, 1])
        #expect(normalized(annexB) == annexB)
    }

    @Test func matchesLanguagesAcrossPlayersWithoutAssumingIdenticalTrackIDs() {
        let local = [MediaTrack(id: "1", label: "English", language: "eng"),
                     MediaTrack(id: "2", label: "Spanish", language: "spa")]
        let spanish = MediaTrack(id: "0", label: "Español", language: "es-MX")
        #expect(MediaTrack.match("2", from: local, to: [spanish]) == "0")
        #expect(MediaTrack.match("0", from: [spanish], to: local) == "2")
        #expect(MediaTrack.match("1", from: local, to: [spanish]) == nil)
        #expect(MediaTrack.match("no", from: [], to: local) == nil)
    }

    @Test func acceptsOnlyExistingLocalVideoFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appendingPathComponent("other.txt")
        let empty = folder.appendingPathComponent("empty.mp4")
        try Data("hi".utf8).write(to: text)
        try Data().write(to: empty)
        for file in [URL(string: "https://example.invalid/movie.mp4")!, text, empty,
                     folder.appendingPathComponent("missing.mp4")] {
            await #expect(throws: SpoolError.self) {
                _ = try await AirPlaySource.prepare(file) { _ in }
            }
        }
        let broken = folder.appendingPathComponent("broken.mkv")
        try Data("not a movie".utf8).write(to: broken)
        await #expect(throws: SpoolError.self) {
            _ = try await AirPlaySource.prepare(broken) { _ in }
        }
        #expect(try String(contentsOf: broken, encoding: .utf8) == "not a movie")
    }

    @Test func directSourceNeverDeletesOriginalOrResolvesExternalReferences() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).MP4")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var candidate: AirPlaySource? = try await AirPlaySource.prepare(file) { _ in Issue.record("Unexpected remux") }
        #expect(candidate?.url == file)
        #expect(candidate?.asset().referenceRestrictions == .forbidAll)
        candidate = nil
        #expect(try Data(contentsOf: file) == Data([1, 2, 3]))
    }

    // The optional integration clips are synthetic. No test selects an AirPlay receiver.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPOOL_AIRPLAY_FIXTURES"] != nil))
    func opensLegacyHEVCInApplePlayerWithoutChangingOriginal() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SPOOL_AIRPLAY_FIXTURES"]))
        let fixture = directory.appendingPathComponent("hevc.mkv")
        // Locate the real codec configuration rather than assuming a particular
        // byte offset or depending on a specific encoder's output.
        var input: UnsafeMutablePointer<AVFormatContext>?
        defer { avformat_close_input(&input) }
        try #require(avformat_open_input(&input, fixture.path, av_find_input_format("matroska"), nil) >= 0)
        let context = try #require(input)
        try #require(context.pointee.nb_streams > 0)
        let video = try #require(context.pointee.streams[0]?.pointee.codecpar?.pointee)
        try #require(video.codec_id == AV_CODEC_ID_HEVC && video.extradata_size > 23)
        let header = Data(bytes: try #require(video.extradata), count: Int(video.extradata_size))
        try #require(header.first == 1)
        var bytes = try Data(contentsOf: fixture)
        let record = try #require(bytes.range(of: header))
        bytes[record.lowerBound] = 0
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mkv")
        try bytes.write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = try await AirPlaySource.prepare(file) { _ in }
        let playback = try await AirPlayPlayback(source: source, continuing: nil, silent: true)
        defer { playback.stop() }
        playback.start(at: 1, paused: true, settings: PlaybackSettings())
        for _ in 0..<120 where playback.position == nil && !playback.failed {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(playback.position != nil && !playback.failed)
        #expect(playback.player.isMuted && playback.player.rate == 0 && !playback.player.allowsExternalPlayback)
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPOOL_AIRPLAY_FIXTURES"] != nil))
    func skipsIncompatibleTracksAndCancelsPreparation() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SPOOL_AIRPLAY_FIXTURES"]))
        for name in ["unsupported.mkv", "unsupported-audio.mkv"] {
            let file = directory.appendingPathComponent(name)
            let original = try Data(contentsOf: file)
            await #expect(throws: SpoolError.self) {
                _ = try await AirPlaySource.prepare(file) { _ in }
            }
            #expect(try Data(contentsOf: file) == original)
        }
        let file = directory.appendingPathComponent("second.mkv")
        let task = Task {
            try await AirPlaySource.prepare(file) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPOOL_AIRPLAY_FIXTURES"] != nil))
    func playsLocalAndRemuxedVideoAndCleansUp() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SPOOL_AIRPLAY_FIXTURES"]))
        for name in ["first.mp4", "index.mov", "second.mkv", "hevc.mkv", "silent-audio.mkv"] {
            let file = directory.appendingPathComponent(name)
            let original = try Data(contentsOf: file)
            let prepared = try await exercise(file)
            if name.hasSuffix(".mkv") {
                #expect(prepared != file)
                #expect(!FileManager.default.fileExists(atPath: prepared.deletingLastPathComponent().path))
            } else {
                #expect(prepared == file)
            }
            #expect(try Data(contentsOf: file) == original)
        }
    }

    private func exercise(_ file: URL) async throws -> URL {
        let source = try await AirPlaySource.prepare(file) { _ in }
        let playback = try await AirPlayPlayback(source: source, continuing: nil, silent: true)
        defer { playback.stop() }
        let settings = PlaybackSettings()
        settings.speed = 1.5
        playback.start(at: 2.5, paused: true, settings: settings)
        let player = playback.player
        #expect(!player.allowsExternalPlayback && player.isMuted && player.volume == 0)
        #expect(player.currentItem === playback.item)
        #expect(player.defaultRate == 1.5)
        for _ in 0..<120 where playback.position == nil && !playback.failed {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(!playback.failed, "Could not open \(file.lastPathComponent)")
        #expect(abs(try #require(playback.position) - 2.5) < 0.1)
        #expect(player.rate == 0)
        if file.lastPathComponent == "silent-audio.mkv" {
            #expect(playback.audio.choices.count == 2)
            playback.audio.select("1", in: playback.item)
            #expect(playback.audio.selected(in: playback.item) == "1")
            #expect(playback.subtitles.choices.map(\.language) == ["en", "es"])
            playback.subtitles.select("1", in: playback.item)
            #expect(playback.subtitles.selected(in: playback.item) == "1")
            playback.subtitles.select("no", in: playback.item)
            #expect(playback.subtitles.selected(in: playback.item) == nil)
            try await checkCaptions(source.asset())
        } else {
            player.play()
            for _ in 0..<80 where (playback.position ?? 0) < 2.8 { try await Task.sleep(for: .milliseconds(25)) }
            player.pause()
            #expect((playback.position ?? 0) > 2.7)
            playback.seek(to: 1)
            playback.seek(to: 2)
            for _ in 0..<120 where playback.position == nil { try await Task.sleep(for: .milliseconds(25)) }
            #expect(abs(try #require(playback.position) - 2) < 0.1)
        }
        return source.url
    }

    private func checkCaptions(_ asset: AVURLAsset) async throws {
        let tracks = try await asset.loadTracks(withMediaType: .subtitle)
        try #require(tracks.count == 2)
        for track in tracks {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(output)
            try #require(reader.startReading())
            var captions = [String]()
            while let sample = output.copyNextSampleBuffer() {
                guard let buffer = sample.dataBuffer, buffer.dataLength > 2 else { continue }
                var bytes = [UInt8](repeating: 0, count: buffer.dataLength)
                try #require(CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: bytes.count, destination: &bytes) == noErr)
                let length = Int(bytes[0]) * 256 + Int(bytes[1])
                let caption = String(decoding: bytes.dropFirst(2).prefix(length), as: UTF8.self)
                let time = sample.presentationTimeStamp.seconds
                #expect(abs(time - (captions.isEmpty ? 1 : 5)) < 0.1)
                captions.append(caption)
            }
            #expect(captions == ["First caption", "Second caption"])
        }
    }
}
