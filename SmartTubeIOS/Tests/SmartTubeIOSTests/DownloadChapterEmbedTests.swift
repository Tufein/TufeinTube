import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// W18 chapter embedding: pure chapter normalization + box parsing, and a
// generated-media integration test through the real
// `DownloadMetadataEmbedder.rewritePassthrough` path. Fixtures are written by
// AVAssetWriter/AVAudioFile in test code (no network, no sleeps); tests cancel
// gracefully when the host cannot create media.

@Suite("Chapter sample normalization")
struct ChapterSampleNormalizationTests {

    @Test("chapters are sorted, de-duplicated and clamped to the duration")
    func sortedDeduplicatedClamped() {
        let samples = MP4ChapterTrackInjector.chapterSamples(
            from: [
                Chapter(title: "Late", startTime: 1.0),
                Chapter(title: "First", startTime: 0.0),
                Chapter(title: "Duplicate", startTime: 1.0),
                Chapter(title: "Beyond", startTime: 9.0),
            ],
            duration: 2.0)

        #expect(samples.map(\.title) == ["First", "Late"])
        #expect(samples.map(\.startMilliseconds) == [0, 1000])
        #expect(samples.map(\.durationMilliseconds) == [1000, 1000])
    }

    @Test("first chapter is pinned to zero, empty titles dropped")
    func firstPinnedToZero() {
        let samples = MP4ChapterTrackInjector.chapterSamples(
            from: [
                Chapter(title: "Mid", startTime: 0.5),
                Chapter(title: "   ", startTime: 1.0),
                Chapter(title: "End", startTime: 1.5),
            ],
            duration: 2.0)

        #expect(samples.map(\.title) == ["Mid", "End"])
        #expect(samples.map(\.startMilliseconds) == [0, 1500])
        #expect(samples.map(\.durationMilliseconds) == [1500, 500])
    }

    @Test("fewer than two usable chapters yields nothing")
    func nothingUsable() {
        #expect(
            MP4ChapterTrackInjector.chapterSamples(
                from: [Chapter(title: "Only", startTime: 0)], duration: 2
            ).isEmpty)
        #expect(MP4ChapterTrackInjector.chapterSamples(from: [], duration: 2).isEmpty)
        #expect(
            MP4ChapterTrackInjector.chapterSamples(
                from: [Chapter(title: "A", startTime: 0), Chapter(title: "B", startTime: 1)],
                duration: 0
            ).isEmpty)
    }

    @Test("sample payload is a 16-bit length prefix plus UTF-8")
    func payloadEncoding() {
        let title = "ü🎬"
        let text = Data(title.utf8)
        let sample = MP4ChapterTrackInjector.ChapterSample(
            startMilliseconds: 0, durationMilliseconds: 1, title: title)
        #expect(sample.payload == Data([UInt8(text.count >> 8), UInt8(text.count & 0xFF)]) + text)
    }
}

@Suite("MP4 box parsing")
struct MP4BoxParsingTests {

    @Test("nested boxes parse with their payload ranges")
    func nestedBoxes() throws {
        let mvhdType: UInt32 = 0x6D76_6864
        let moovType: UInt32 = 0x6D6F_6F76
        let inner = MP4ChapterTrackInjector.box(mvhdType, Data(repeating: 0xAB, count: 8))
        let outer = MP4ChapterTrackInjector.box(moovType, inner + inner)

        let top = try #require(MP4ChapterTrackInjector.parseBoxHeaders(outer, in: 0..<outer.count))
        #expect(top.count == 1)
        #expect(top[0].type == moovType)
        #expect(top[0].headerSize == 8)
        #expect(top[0].payloadStart == 8)

        let children = try #require(
            MP4ChapterTrackInjector.parseBoxHeaders(outer, in: top[0].payloadStart..<outer.count))
        #expect(children.map(\.type) == [mvhdType, mvhdType])
        #expect(children.map(\.size) == [16, 16])
    }

    @Test("64-bit box sizes are honoured")
    func largeSize() throws {
        var data = MP4ChapterTrackInjector.u32Data(1)
        data.append(MP4ChapterTrackInjector.u32Data(0x6D64_6174))  // mdat
        data.append(MP4ChapterTrackInjector.u64Data(24))
        data.append(Data(repeating: 0, count: 8))

        let headers = try #require(MP4ChapterTrackInjector.parseBoxHeaders(data, in: 0..<data.count))
        #expect(headers.count == 1)
        #expect(headers[0].headerSize == 16)
        #expect(headers[0].size == 24)
        #expect(headers[0].end == data.count)
    }

    @Test("truncated or oversized boxes are rejected")
    func malformed() {
        var oversized = MP4ChapterTrackInjector.u32Data(100)
        oversized.append(MP4ChapterTrackInjector.u32Data(0x6D6F_6F76))
        #expect(MP4ChapterTrackInjector.parseBoxHeaders(oversized, in: 0..<oversized.count) == nil)
        #expect(MP4ChapterTrackInjector.parseBoxHeaders(Data([0, 0, 0, 8, 0x6D]), in: 0..<5) == nil)
    }
}

@Suite("Chapter track injection")
struct ChapterTrackInjectionTests {

    private let chapters = [
        Chapter(title: "Intro", startTime: 0),
        Chapter(title: "Middle", startTime: 0.5),
        Chapter(title: "Finale", startTime: 1.0),
    ]

    private func tempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadChapterEmbedTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func chapterGroups(
        of asset: AVURLAsset
    ) async throws -> [(title: String, timeRange: CMTimeRange)] {
        let locales = try await asset.load(.availableChapterLocales)
        guard let locale = locales.first else { return [] }
        let groups = try await asset.loadChapterMetadataGroups(withTitleLocale: locale)
        return groups.map { group in
            (title: group.items.compactMap { $0.value as? String }.joined(), timeRange: group.timeRange)
        }
    }

    @Test("injection into a non-media file refuses and leaves it untouched")
    func garbageUntouched() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chapter-garbage-\(UUID().uuidString).mp4")
        let bytes = Data("definitely not media".utf8)
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(
            !MP4ChapterTrackInjector.inject(
                into: url, chapters: chapters, duration: GeneratedMedia.duration))
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test("writer fixture through the real embedder: mp4 chapters read back with titles and times")
    func mp4RoundTrip() async throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input.mp4")
        guard await GeneratedMedia.writeVideo(to: input) else {
            try Test.cancel("AVAssetWriter cannot create test media on this host")
        }
        let subtitleURL = directory.appendingPathComponent("subs.vtt")
        try Data(
            "WEBVTT\n\n00:00.000 --> 00:01.000\nHello\n\n00:01.000 --> 00:02.000\nWorld\n".utf8
        ).write(to: subtitleURL)
        let output = directory.appendingPathComponent("output.mp4")

        try await DownloadMetadataEmbedder.rewritePassthrough(
            .init(
                inputURL: input, outputURL: output, fileType: .mp4,
                metadataItems: DownloadMetadataEmbedder.metadataItems(
                    title: "Probe Title", channelTitle: "Probe Channel", artworkData: nil),
                subtitleVTTURL: subtitleURL, subtitleLanguageCode: "en",
                chapters: chapters))

        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - GeneratedMedia.duration) < 0.2)
        #expect(try await asset.load(.isPlayable))
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        // wvtt subtitle track + the injected chapter text track.
        #expect(try await asset.loadTracks(withMediaType: .text).count == 2)
        let metadata = try await asset.load(.metadata)
        #expect(metadata.contains { $0.identifier == .iTunesMetadataSongName })

        let groups = try await chapterGroups(of: asset)
        #expect(groups.map(\.title) == ["Intro", "Middle", "Finale"])
        #expect(abs(groups[0].timeRange.start.seconds) < 0.01)
        #expect(abs(groups[1].timeRange.start.seconds - 0.5) < 0.01)
        #expect(abs(groups[2].timeRange.start.seconds - 1.0) < 0.01)
        #expect(abs(groups[2].timeRange.end.seconds - GeneratedMedia.duration) < 0.01)
    }

    @Test("writer fixture through the real embedder: m4a chapters read back")
    func m4aRoundTrip() async throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input.m4a")
        guard GeneratedMedia.writeAudio(to: input) else {
            try Test.cancel("AVAudioFile cannot create test audio on this host")
        }
        let output = directory.appendingPathComponent("output.m4a")
        let audioChapters = [
            Chapter(title: "Intro", startTime: 0),
            Chapter(title: "Middle", startTime: 0.25),
            Chapter(title: "Finale", startTime: 0.5),
        ]

        try await DownloadMetadataEmbedder.rewritePassthrough(
            .init(
                inputURL: input, outputURL: output, fileType: .m4a,
                metadataItems: DownloadMetadataEmbedder.metadataItems(
                    title: "Probe Title", channelTitle: "Probe Channel", artworkData: nil),
                chapters: audioChapters))

        let asset = AVURLAsset(url: output)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        let groups = try await chapterGroups(of: asset)
        #expect(groups.map(\.title) == ["Intro", "Middle", "Finale"])
        #expect(abs(groups[1].timeRange.start.seconds - 0.25) < 0.01)
        #expect(abs(groups[2].timeRange.end.seconds - 1.0) < 0.01)
    }

    @Test("no chapters requested: no chapter track is added")
    func noChaptersNoTrack() async throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input.mp4")
        guard await GeneratedMedia.writeVideo(to: input) else {
            try Test.cancel("AVAssetWriter cannot create test media on this host")
        }
        let output = directory.appendingPathComponent("output.mp4")

        try await DownloadMetadataEmbedder.rewritePassthrough(
            .init(
                inputURL: input, outputURL: output, fileType: .mp4,
                metadataItems: DownloadMetadataEmbedder.metadataItems(
                    title: "Probe Title", channelTitle: "Probe Channel", artworkData: nil)))

        let asset = AVURLAsset(url: output)
        #expect(try await asset.loadTracks(withMediaType: .text).isEmpty)
        #expect(try await asset.load(.availableChapterLocales).isEmpty)
    }
}

/// Deterministic 2 s media written by AVAssetWriter/AVAudioFile.
private enum GeneratedMedia {
    static let width = 64
    static let height = 64
    static let frameRate: Int32 = 10
    static let duration = 2.0

    /// A tiny H.264 MP4: alternating solid frames, no audio.
    static func writeVideo(to url: URL) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
            ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<Int(duration * Double(frameRate)) {
            while !input.isReadyForMoreMediaData { await Task.yield() }
            guard let pool = adaptor.pixelBufferPool else { return false }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                let pixelBuffer = buffer
            else { return false }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                memset(base, frame.isMultiple(of: 2) ? 0x40 : 0x90, CVPixelBufferGetDataSize(pixelBuffer))
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            guard
                adaptor.append(
                    pixelBuffer,
                    withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: frameRate))
            else { return false }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }

    /// A 1 s AAC `.m4a` sine tone via AVAudioFile.
    static func writeAudio(to url: URL) -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1),
            let file = try? AVAudioFile(
                forWriting: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 64000,
                ]),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)
        else { return false }
        buffer.frameLength = 44100
        if let channel = buffer.floatChannelData?[0] {
            for frame in 0..<44100 {
                channel[frame] = sin(Float(frame) * 0.05) * 0.2
            }
        }
        return (try? file.write(from: buffer)) != nil
    }
}
