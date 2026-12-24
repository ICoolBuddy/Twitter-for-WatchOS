import XCTest
#if canImport(AVFoundation)
import AVFoundation
#endif
@testable import XKit

/// X's best sound put into a smaller MP4 (`SoundTrack`). The clip in Fixtures/Sound is made with ffmpeg:
/// five seconds with a 440 Hz tone in mono, and as separate sound 440 Hz left and 660 Hz right.
final class SoundTrackTests: XCTestCase {
    private let base = URL(string: "https://video.example.com/ext/1/pl/master.m3u8?tag=12")!
    private let master = """
    #EXTM3U
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="en, auto",URI="/ext/1/pl/s0/s.m3u8"
    #EXT-X-MEDIA:NAME="Audio",TYPE=AUDIO,GROUP-ID="audio-128000",AUTOSELECT=YES,URI="/ext/1/pl/mp4a/128000/c.m3u8"
    #EXT-X-MEDIA:NAME="Audio",TYPE=AUDIO,GROUP-ID="audio-32000",AUTOSELECT=YES,URI="/ext/1/pl/mp4a/32000/a.m3u8"
    #EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=676541,BANDWIDTH=865305,RESOLUTION=720x1280,CODECS="mp4a.40.2,avc1.64001F",AUDIO="audio-128000"
    /ext/1/pl/avc1/720x1280/v.m3u8
    #EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=987194,BANDWIDTH=331705,RESOLUTION=320x568,CODECS="mp4a.40.2,avc1.4D401E",AUDIO="audio-32000"
    /ext/1/pl/avc1/320x568/w.m3u8
    """

    func testBestSoundPlaylist() {
        XCTAssertEqual(SoundTrack.bestPlaylist(in: master, at: base)?.absoluteString,
                       "https://video.example.com/ext/1/pl/mp4a/128000/c.m3u8")
        // Older videos have picture and sound together.
        XCTAssertNil(SoundTrack.bestPlaylist(in: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=832000\n/a.m3u8", at: base))
        XCTAssertNil(SoundTrack.bestPlaylist(in: "", at: base))
    }

    func testWhatTheWatchSaves() {
        func urls(_ bitrates: [Int]) -> [String] {
            let variants = bitrates.map { XVideoVariant(url: URL(string: "https://e.com/\($0)")!, bitrate: $0, contentType: "video/mp4") }
            return XMedia(id: "1", type: .video, url: base, width: 1, height: 1, variants: variants).mp4sToSave.map(\.lastPathComponent)
        }
        XCTAssertEqual(urls([2_176_000, 256_000, 832_000]), ["2176000", "832000", "256000"])
        XCTAssertEqual(urls([632_000, 10_368_000, 950_000, 2_176_000]), ["10368000", "2176000", "950000", "632000"])
        XCTAssertEqual(urls([0]), ["0"])
        XCTAssertEqual(urls([2_176_000]), ["2176000"])
        XCTAssertEqual(urls([]), [])
    }

    func testSoundParts() {
        let list = "#EXTM3U\n#EXT-X-MAP:URI=\"/aud/0.mp4\"\n#EXTINF:3.0,\n/aud/1.m4s\n#EXTINF:1.0,\n/aud/2.m4s\n#EXT-X-ENDLIST\n"
        XCTAssertEqual(SoundTrack.parts(in: list, at: base)?.map(\.path), ["/aud/0.mp4", "/aud/1.m4s", "/aud/2.m4s"])
        XCTAssertNil(SoundTrack.parts(in: list.replacingOccurrences(of: "#EXT-X-ENDLIST", with: ""), at: base))
        XCTAssertNil(SoundTrack.parts(in: list.replacingOccurrences(of: "#EXTINF:1.0,", with: "#EXT-X-DISCONTINUITY"), at: base))
        XCTAssertNil(SoundTrack.parts(in: "#EXTM3U\n#EXTINF:3.0,\n/a.ts\n#EXT-X-ENDLIST", at: base))
    }

    private func copies() throws -> (video: URL, sound: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let result = (folder.appendingPathComponent("v.mp4"), folder.appendingPathComponent("s.mp4"))
        try Fixtures.data("Sound/picture.mp4").write(to: result.0)
        try Fixtures.data("Sound/sound.mp4").write(to: result.1)
        return result
    }

    func testPutsTheSoundIn() throws {
        let (video, sound) = try copies()
        let before = try Data(contentsOf: video), added = try Data(contentsOf: sound)
        XCTAssertTrue(try SoundTrack.put(sound, into: video))
        let after = try Data(contentsOf: video)
        XCTAssertGreaterThan(after.count, before.count + added.count)
        // Only the old index's name changed in what was there.
        XCTAssertEqual(zip(before, after).filter { $0 != $1 }.count, 4)
        XCTAssertNotNil(after.range(of: added))
        // The joined file is a file like any other: once more works too.
        XCTAssertTrue(try SoundTrack.put(sound, into: video))
    }

    func testBrokenFilesAreLeftAlone() throws {
        let (video, sound) = try copies()
        let good = try Data(contentsOf: sound), clip = try Data(contentsOf: video)
        // Cut anywhere, or a part missing or twice: never a crash, never a changed video.
        let second = try XCTUnwrap(good.range(of: Data("styp".utf8))).lowerBound - 4
        let third = try XCTUnwrap(good.range(of: Data("styp".utf8), in: (second + 8)..<good.count)).lowerBound - 4
        var bad = stride(from: 0, to: good.count, by: 997).map { good.prefix($0) }.filter { $0.count != second && $0.count != third }
        bad.append(good.prefix(second) + good.suffix(from: third))
        bad.append(good.prefix(third) + good.suffix(from: second))
        bad.append(clip)
        for data in bad {
            try Data(data).write(to: sound)
            XCTAssertFalse(try SoundTrack.put(sound, into: video), "\(data.count) bytes")
        }
        XCTAssertEqual(try Data(contentsOf: video), clip)
        try good.write(to: sound)
        for length in stride(from: 0, to: clip.count, by: 499) {
            let cut = Data(clip.prefix(length))
            try cut.write(to: video)
            if try !SoundTrack.put(sound, into: video) { XCTAssertEqual(try Data(contentsOf: video), cut) }
        }
        // Any wrong byte in the headers: no crash.
        for at in 0..<700 {
            var broken = good
            broken[at] = 0xff
            try broken.write(to: sound)
            try clip.write(to: video)
            _ = try SoundTrack.put(sound, into: video)
        }
    }

    #if canImport(AVFoundation)
    /// What decides it: Apple's own reader finds both tracks and decodes the new sound to its end.
    func testAppleReadsTheResult() async throws {
        let (video, sound) = try copies()
        XCTAssertTrue(try SoundTrack.put(sound, into: video))
        let asset = AVURLAsset(url: video)
        let playable = try await asset.load(.isPlayable)
        XCTAssertTrue(playable)
        let pictures = try await asset.loadTracks(withMediaType: .video), sounds = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(pictures.count, 1)
        XCTAssertEqual(sounds.count, 1)
        let track = try XCTUnwrap(sounds.first)
        let seconds = try await track.load(.timeRange).duration.seconds
        XCTAssertEqual(seconds, 5, accuracy: 0.1)
        let format = try await track.load(.formatDescriptions).first
        XCTAssertEqual(format?.audioStreamBasicDescription?.mChannelsPerFrame, 2)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var left: [Int16] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var samples = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: samples.count * 2, destination: &samples)
            left += stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(Double(left.count) / 44100, 5, accuracy: 0.1)
        // The tone all the way: 440 Hz crosses zero 880 times in each second.
        for second in 0..<4 {
            let part = left[(second * 44100 + 4410)..<((second + 1) * 44100 + 4410)]
            let crossings = zip(part, part.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            XCTAssertEqual(Double(crossings), 880, accuracy: 12, "second \(second)")
        }
    }
    #endif
}
