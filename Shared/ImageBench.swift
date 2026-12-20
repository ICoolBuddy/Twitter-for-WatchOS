#if DEBUG
import Foundation
import ImageIO
import CoreGraphics

/// DEBUG-only measurement of "is the picture there when its row appears?"
/// (`-PerchImageBench <run>`): images of the host `bench.invalid` are drawn locally and
/// delivered through one simulated slow link, and every `RemoteImage` reports whether it
/// was ready in its first frame, how long it stayed grey otherwise, or that the reader
/// scrolled past before it ever arrived.
enum ImageBench {
    static let host = "bench.invalid"
    static let run = UserDefaults.standard.string(forKey: "PerchImageBench")
    static var enabled: Bool { run != nil }

    // MARK: The link

    /// One shared pipe, handed out in 4 KB chunks, so parallel downloads slow each other
    /// down and a cancelled one stops costing anything, as on the real connection.
    actor Link {
        private var freeAt = Date.distantPast
        private(set) var bytes = 0
        let rate: Double
        init(rate: Double) { self.rate = rate }

        func reserve(_ n: Int) -> Date {
            freeAt = max(freeAt, Date()).addingTimeInterval(Double(n) / rate)
            bytes += n
            return freeAt
        }
    }

    static let link: Link = {
        let kb = UserDefaults.standard.double(forKey: "PerchImageBenchKBps")
        return Link(rate: (kb > 0 ? kb : 150) * 1000)
    }()
    private static let latency: Duration = .milliseconds(120)

    static func transfer(bytes: Int) async throws {
        try await Task.sleep(for: latency)
        var left = bytes
        while left > 0 {
            let chunk = min(4096, left)
            let due = await link.reserve(chunk)
            let wait = due.timeIntervalSinceNow
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            try Task.checkCancellation()
            left -= chunk
        }
    }

    static func fetch(_ url: URL) async throws -> Data {
        let name = url.absoluteString
        let (w, h, size): (Int, Int, Int)
        if name.contains("avatar") { (w, h, size) = (73, 73, 4_000) }
        else if name.contains("name=240x240") { (w, h, size) = (240, 180, 9_000) }
        else if name.contains("name=medium") { (w, h, size) = (675, 1200, 120_000) }
        else { (w, h, size) = (680, 510, 50_000) }
        try await transfer(bytes: size)
        // Padded after the JPEG's end marker, so the app's speed estimate sees real sizes.
        var data = draw(name, w, h)
        if data.count < size { data.append(Data(count: size - data.count)) }
        return data
    }

    private static func draw(_ name: String, _ w: Int, _ h: Int) -> Data {
        let seed = name.utf8.reduce(UInt32(17)) { $0 &* 31 &+ UInt32($1) }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        for i in 0..<12 {
            let v = CGFloat((seed >> UInt32(i % 24)) & 0xFF) / 255
            c.setFillColor(red: v, green: CGFloat(i) / 12, blue: 1 - v, alpha: 1)
            c.fill(CGRect(x: 0, y: h * i / 12, width: w, height: h / 12 + 1))
        }
        let out = NSMutableData()
        guard let image = c.makeImage(),
              let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    // MARK: What the reader saw

    private static let lock = NSLock()
    private static var shown = 0, ready = 0, gone = 0
    private static var waits: [Double] = []

    static func appeared(_ url: URL, ready isReady: Bool) {
        guard enabled, url.host == host else { return }
        lock.withLock { shown += 1; if isReady { ready += 1 } }
    }
    static func arrived(_ url: URL, after seconds: Double) {
        guard enabled, url.host == host else { return }
        lock.withLock { waits.append(seconds) }
    }
    static func left(_ url: URL) {
        guard enabled, url.host == host else { return }
        lock.withLock { gone += 1 }
    }

    static func summary() async -> String {
        let kb = await link.bytes / 1000
        return lock.withLock {
            let sorted = waits.sorted()
            let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            return String(format: "shown=%d ready=%d late=%d never=%d median=%.0fms worst=%.0fms total=%.1fs kb=%d",
                          shown, ready, waits.count, gone, median * 1000, (sorted.last ?? 0) * 1000,
                          waits.reduce(0, +), kb)
        }
    }
}
#endif
