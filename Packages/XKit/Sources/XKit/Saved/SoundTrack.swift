import Foundation

/// X's MP4s carry better sound the bigger their picture is (32 kbit/s mono in the smallest, 64 in the
/// middle one, 128 in the biggest). Its streaming playlist has the best sound on its own, in parts of
/// three seconds: this finds those parts, and puts them into an MP4 in place of its own sound.
/// Everything here answers nil for what it does not know: the MP4 is then kept as X made it.
public enum SoundTrack {
    // MARK: Playlists

    /// The playlist of the best sound, from the video's main playlist.
    public static func bestPlaylist(in master: String, at base: URL) -> URL? {
        let lines = master.split(whereSeparator: \.isNewline).map(String.init)
        let best = lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF:") }.map(attributes)
            .max { (Int($0["BANDWIDTH"] ?? "") ?? 0) < (Int($1["BANDWIDTH"] ?? "") ?? 0) }
        guard let group = best?["AUDIO"] else { return nil }
        let sound = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") }.map(attributes)
            .first { $0["TYPE"] == "AUDIO" && $0["GROUP-ID"] == group }
        return sound?["URI"].flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
    }

    /// The files of a sound playlist in order, the header first.
    public static func parts(in playlist: String, at base: URL) -> [URL]? {
        var header: URL?
        var parts: [URL] = []
        for line in playlist.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-MAP:") {
                let map = attributes(line)
                guard header == nil, map["BYTERANGE"] == nil, let uri = map["URI"] else { return nil }
                header = URL(string: uri, relativeTo: base)?.absoluteURL
            } else if line.hasPrefix("#EXT-X-BYTERANGE") || line.hasPrefix("#EXT-X-KEY")
                        || line.hasPrefix("#EXT-X-DISCONTINUITY") {
                return nil
            } else if !line.hasPrefix("#"), !line.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let url = URL(string: line, relativeTo: base)?.absoluteURL else { return nil }
                parts.append(url)
            }
        }
        // Without the end mark the list may not be the whole video.
        guard let header, !parts.isEmpty, playlist.contains("#EXT-X-ENDLIST") else { return nil }
        return [header] + parts
    }

    /// `#TAG:A=1,B="x,y"` as a dictionary.
    private static func attributes(_ line: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = "", value = "", inValue = false, quoted = false
        guard let colon = line.firstIndex(of: ":") else { return [:] }
        for c in line[line.index(after: colon)...] {
            if c == "\"" { quoted.toggle() }
            else if c == "=", !inValue { inValue = true }
            else if c == ",", !quoted {
                result[key.trimmingCharacters(in: .whitespaces)] = value
                key = ""; value = ""; inValue = false
            } else if inValue { value.append(c) } else { key.append(c) }
        }
        if !key.isEmpty { result[key.trimmingCharacters(in: .whitespaces)] = value }
        return result
    }

    // MARK: The file

    /// Puts `sound` (the playlist's files one after the other) into the MP4 at `video`, in place of its own
    /// sound. The picture is not touched: the sound goes to the end of the file, followed by a new index.
    /// False: not a pair this understands, and `video` is as it was. An error while writing leaves a
    /// file that is not usable.
    public static func put(_ sound: URL, into video: URL) throws -> Bool {
        let soundData = try Data(contentsOf: sound, options: .mappedIfSafe)
        let videoData = try Data(contentsOf: video, options: .mappedIfSafe)
        guard let track = Track(fragments: Bytes(soundData)) else { return false }
        let file = Bytes(videoData)
        guard let top = file.boxes(in: 0..<file.count),
              let moov = top.first(where: { $0.type == "moov" }), moov.header == 8,
              !top.contains(where: { $0.type == "moof" }),
              // The new boxes go behind the last one: it has to end where the file does.
              top.last?.range.upperBound == file.count,
              file.count + soundData.count < Int(Int32.max) - 64 * 1024 * 1024,
              let index = track.index(replacingSoundIn: file, moov: moov, soundAt: file.count + 8) else { return false }

        let out = try FileHandle(forUpdating: video)
        defer { try? out.close() }
        try out.seekToEnd()
        try out.write(contentsOf: be32(8 + soundData.count) + Data("mdat".utf8))
        var at = 0
        while at < soundData.count {
            let end = min(at + 1_048_576, soundData.count)
            try out.write(contentsOf: soundData.subdata(in: (soundData.startIndex + at)..<(soundData.startIndex + end)))
            at = end
        }
        try out.write(contentsOf: index)
        // Last: until here the file still plays with its own sound.
        try out.seek(toOffset: UInt64(moov.range.lowerBound + 4))
        try out.write(contentsOf: Data("free".utf8))
        return true
    }

    fileprivate static func be32(_ n: Int) -> Data {
        let v = UInt32(clamping: n)
        return Data([UInt8(v >> 24), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)])
    }

    fileprivate static func box(_ type: String, _ content: Data) -> Data {
        be32(8 + content.count) + Data(type.utf8) + content
    }
}

private struct Box {
    let type: String
    /// The whole box.
    let range: Range<Int>
    /// How long its size and type are.
    let header: Int
    var content: Range<Int> { (range.lowerBound + header)..<range.upperBound }
}

/// Reads a file that may be broken: everything outside it is nil. So is every number from 2^31 on:
/// `Int` has 32 bits on older Watches, and nothing real here is that big.
private struct Bytes {
    let data: Data
    var count: Int { data.count }

    init(_ data: Data) { self.data = data }

    func u8(_ at: Int) -> Int? {
        at >= 0 && at < data.count ? Int(data[data.startIndex + at]) : nil
    }

    func u32(_ at: Int) -> Int? {
        guard at >= 0, at <= data.count - 4 else { return nil }
        let i = data.startIndex + at
        guard data[i] < 0x80 else { return nil }
        return Int(data[i]) << 24 | Int(data[i + 1]) << 16 | Int(data[i + 2]) << 8 | Int(data[i + 3])
    }

    func u64(_ at: Int) -> Int? {
        guard u32(at) == 0 else { return nil }
        return u32(at + 4)
    }

    func slice(_ range: Range<Int>) -> Data {
        data.subdata(in: (data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound))
    }

    func boxes(in range: Range<Int>) -> [Box]? {
        var result: [Box] = []
        var at = range.lowerBound
        while at < range.upperBound {
            guard at + 8 <= range.upperBound, var size = u32(at) else { return nil }
            var header = 8
            if size == 1 {
                guard let long = u64(at + 8) else { return nil }
                size = long
                header = 16
            }
            guard size >= header, size <= range.upperBound - at else { return nil }
            result.append(Box(type: String(decoding: slice((at + 4)..<(at + 8)), as: UTF8.self),
                              range: at..<(at + size), header: header))
            at += size
        }
        return result
    }

    func box(_ path: String..., in range: Range<Int>) -> Box? {
        var range = range
        var found: Box?
        for type in path {
            guard let next = boxes(in: range)?.first(where: { $0.type == type }) else { return nil }
            found = next
            range = next.content
        }
        return found
    }
}

/// The sound's parts as one track.
private struct Track {
    private struct Chunk {
        let offset: Int
        let samples: Int
    }

    private let file: Bytes
    private let trak: Box
    private var chunks: [Chunk] = []
    private var sizes: [Int] = []
    /// (how many in a row, how long each)
    private var durations: [(count: Int, each: Int)] = []
    private var length = 0

    init?(fragments file: Bytes) {
        self.file = file
        guard let top = file.boxes(in: 0..<file.count),
              let moov = top.first(where: { $0.type == "moov" }),
              let inside = file.boxes(in: moov.content),
              inside.filter({ $0.type == "trak" }).count == 1,
              let trak = inside.first(where: { $0.type == "trak" }),
              let handler = file.box("mdia", "hdlr", in: trak.content),
              handler.content.count >= 12,
              file.slice((handler.content.lowerBound + 8)..<(handler.content.lowerBound + 12)) == Data("soun".utf8)
        else { return nil }
        self.trak = trak
        let trex = file.box("mvex", "trex", in: moov.content)?.content.lowerBound
        let usualDuration = trex.flatMap { file.u32($0 + 12) } ?? 0
        let usualSize = trex.flatMap { file.u32($0 + 16) } ?? 0

        for moof in top where moof.type == "moof" {
            guard let trafs = file.boxes(in: moof.content)?.filter({ $0.type == "traf" }), trafs.count == 1,
                  let boxes = file.boxes(in: trafs[0].content),
                  let head = boxes.first(where: { $0.type == "tfhd" })?.content.lowerBound,
                  let flags = file.u32(head) else { return nil }
            // Offsets from the start of a file that no longer exists as one.
            guard flags & 0x1 == 0 else { return nil }
            var at = head + 8
            if flags & 0x2 != 0 { at += 4 }
            var duration = usualDuration, size = usualSize
            if flags & 0x8 != 0 { guard let v = file.u32(at) else { return nil }; duration = v; at += 4 }
            if flags & 0x10 != 0 { guard let v = file.u32(at) else { return nil }; size = v }
            // A part that is missing or came twice would put the sound out of step.
            if let time = boxes.first(where: { $0.type == "tfdt" })?.content.lowerBound {
                guard let version = file.u8(time),
                      let start = version == 1 ? file.u64(time + 4) : file.u32(time + 4),
                      start == length else { return nil }
            }
            for run in boxes where run.type == "trun" {
                guard read(run, from: moof.range.lowerBound, duration: duration, size: size) else { return nil }
            }
        }
        guard !sizes.isEmpty, length > 0 else { return nil }
    }

    private mutating func read(_ run: Box, from start: Int, duration: Int, size: Int) -> Bool {
        var at = run.content.lowerBound
        guard let flags = file.u32(at), let count = file.u32(at + 4), flags & 0x1 != 0,
              count > 0, count <= file.count, let offset = file.u32(at + 8), offset <= file.count else { return false }
        at += flags & 0x4 != 0 ? 16 : 12
        var total = 0
        for _ in 0..<count {
            var d = duration, s = size
            if flags & 0x100 != 0 { guard let v = file.u32(at) else { return false }; d = v; at += 4 }
            if flags & 0x200 != 0 { guard let v = file.u32(at) else { return false }; s = v; at += 4 }
            if flags & 0x400 != 0 { at += 4 }
            if flags & 0x800 != 0 { at += 4 }
            guard at <= run.range.upperBound, s > 0, s <= file.count - total,
                  d < Int(Int32.max) - length else { return false }
            sizes.append(s)
            if durations.last?.each == d { durations[durations.count - 1].count += 1 } else { durations.append((1, d)) }
            total += s
            length += d
        }
        guard start + offset + total <= file.count else { return false }
        chunks.append(Chunk(offset: start + offset, samples: count))
        return true
    }

    /// The video's index with this track in place of its sound, whose data will start at `soundAt`.
    func index(replacingSoundIn video: Bytes, moov: Box, soundAt: Int) -> Data? {
        guard let boxes = video.boxes(in: moov.content),
              let head = boxes.first(where: { $0.type == "mvhd" }),
              let clock = Self.clock(of: head, in: video), clock.timescale > 0,
              let own = file.box("mdia", "mdhd", in: trak.content).flatMap({ Self.clock(of: $0, in: file) }),
              own.timescale > 0 else { return nil }
        let ticks = (Double(length) / Double(own.timescale) * Double(clock.timescale)).rounded()
        guard ticks < Double(Int32.max) else { return nil }
        let duration = Int(ticks)
        var used = 0
        var hasPicture = false
        var content = Data()
        for box in boxes {
            switch box.type {
            case "mvhd":
                guard let new = Self.setting(duration: max(clock.duration, duration), at: clock.durationAt, of: box, in: video,
                                             wide: clock.wide) else { return nil }
                content += new
            case "trak":
                guard let handler = video.box("mdia", "hdlr", in: box.content)?.content, handler.count >= 12,
                      let id = Self.id(of: box, in: video) else { return nil }
                let kind = video.slice((handler.lowerBound + 8)..<(handler.lowerBound + 12))
                if kind == Data("soun".utf8) { continue }
                if kind == Data("vide".utf8) { hasPicture = true }
                used = max(used, id.value)
                content += video.slice(box.range)
            default:
                content += video.slice(box.range)
            }
        }
        guard hasPicture, let sound = track(id: used + 1, duration: duration, soundAt: soundAt) else { return nil }
        return SoundTrack.box("moov", content + sound)
    }

    private func track(id: Int, duration: Int, soundAt: Int) -> Data? {
        guard let boxes = file.boxes(in: trak.content) else { return nil }
        var content = Data()
        for box in boxes {
            switch box.type {
            case "tkhd":
                guard let at = Self.id(of: box, in: file) else { return nil }
                var new = file.slice(box.range)
                let start = at.at - box.range.lowerBound
                let wide = at.wide
                guard start + (wide ? 16 : 12) <= new.count else { return nil }
                new.replaceSubrange(start..<(start + 4), with: SoundTrack.be32(id))
                let length = wide ? SoundTrack.be32(0) + SoundTrack.be32(duration) : SoundTrack.be32(duration)
                new.replaceSubrange((start + 8)..<(start + 8 + length.count), with: length)
                content += new
            case "mdia":
                guard let media = media(box, soundAt: soundAt) else { return nil }
                content += media
            case "edts":
                // Written for the parts, not for one track.
                continue
            default:
                content += file.slice(box.range)
            }
        }
        return SoundTrack.box("trak", content)
    }

    private func media(_ mdia: Box, soundAt: Int) -> Data? {
        guard let boxes = file.boxes(in: mdia.content) else { return nil }
        var content = Data()
        for box in boxes {
            switch box.type {
            case "mdhd":
                guard let clock = Self.clock(of: box, in: file),
                      let new = Self.setting(duration: length, at: clock.durationAt, of: box, in: file, wide: clock.wide)
                else { return nil }
                content += new
            case "minf":
                guard let inside = file.boxes(in: box.content) else { return nil }
                var info = Data()
                for part in inside {
                    if part.type == "stbl" {
                        guard let table = table(part, soundAt: soundAt) else { return nil }
                        info += table
                    } else {
                        info += file.slice(part.range)
                    }
                }
                content += SoundTrack.box("minf", info)
            default:
                content += file.slice(box.range)
            }
        }
        return SoundTrack.box("mdia", content)
    }

    private func table(_ stbl: Box, soundAt: Int) -> Data? {
        guard let format = file.box("stsd", in: stbl.content) else { return nil }
        let zero = SoundTrack.be32(0)
        var times = zero + SoundTrack.be32(durations.count)
        for run in durations { times += SoundTrack.be32(run.count) + SoundTrack.be32(run.each) }
        var groups: [(first: Int, samples: Int)] = []
        for (i, chunk) in chunks.enumerated() where groups.last?.samples != chunk.samples {
            groups.append((i + 1, chunk.samples))
        }
        var chunking = zero + SoundTrack.be32(groups.count)
        for g in groups { chunking += SoundTrack.be32(g.first) + SoundTrack.be32(g.samples) + SoundTrack.be32(1) }
        var lengths = zero + zero + SoundTrack.be32(sizes.count)
        for size in sizes { lengths += SoundTrack.be32(size) }
        var places = zero + SoundTrack.be32(chunks.count)
        for chunk in chunks { places += SoundTrack.be32(soundAt + chunk.offset) }
        return SoundTrack.box("stbl", file.slice(format.range) + SoundTrack.box("stts", times)
                              + SoundTrack.box("stsc", chunking) + SoundTrack.box("stsz", lengths)
                              + SoundTrack.box("stco", places))
    }

    // MARK: Headers

    /// Timescale and duration of an `mvhd` or `mdhd`, and where the duration is in the file.
    private static func clock(of box: Box, in file: Bytes) -> (timescale: Int, duration: Int, durationAt: Int, wide: Bool)? {
        let at = box.content.lowerBound
        guard let version = file.u8(at) else { return nil }
        let wide = version == 1
        let scaleAt = at + (wide ? 20 : 12)
        guard let scale = file.u32(scaleAt), let duration = wide ? file.u64(scaleAt + 4) : file.u32(scaleAt + 4),
              scaleAt + (wide ? 12 : 8) <= box.range.upperBound else { return nil }
        return (scale, duration, scaleAt + 4, wide)
    }

    private static func setting(duration: Int, at: Int, of box: Box, in file: Bytes, wide: Bool) -> Data? {
        var new = file.slice(box.range)
        let start = at - box.range.lowerBound
        let value = wide ? SoundTrack.be32(0) + SoundTrack.be32(duration) : SoundTrack.be32(duration)
        new.replaceSubrange(start..<(start + value.count), with: value)
        return new
    }

    /// A track's number, from its `tkhd` or from the `trak` around it.
    private static func id(of box: Box, in file: Bytes) -> (value: Int, at: Int, wide: Bool)? {
        guard let head = box.type == "tkhd" ? box : file.box("tkhd", in: box.content),
              let version = file.u8(head.content.lowerBound) else { return nil }
        let at = head.content.lowerBound + (version == 1 ? 20 : 12)
        guard let value = file.u32(at), at + 4 <= head.range.upperBound else { return nil }
        return (value, at, version == 1)
    }
}
