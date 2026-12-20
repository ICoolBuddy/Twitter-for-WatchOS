import Foundation

/// Counts in-flight HTTP requests and recent download throughput so the UI can show a
/// slim "Loading posts · 85 KB/s" status line. Fed by `URLSessionTransport` (per chunk).
public final class TransferMonitor: @unchecked Sendable {
    public struct Snapshot: Sendable {
        public var activeRequests: Int
        public var bytesReceived: Int64
        public var bytesPerSecond: Double

        public init(activeRequests: Int, bytesReceived: Int64, bytesPerSecond: Double) {
            self.activeRequests = activeRequests
            self.bytesReceived = bytesReceived
            self.bytesPerSecond = bytesPerSecond
        }
    }

    public static let shared = TransferMonitor()

    /// Throughput is averaged over this window; with no traffic in it the rate is 0.
    private static let window: TimeInterval = 1.5
    /// Don't divide by a tiny span when a download just started.
    private static let minimumSpan: TimeInterval = 0.3

    private struct Event {
        let date: Date
        let bytes: Int64
    }

    private let lock = NSLock()
    private var activeIDs = Set<UUID>()
    private var bytesReceived: Int64 = 0
    private var events: [Event] = []
    /// The last window that moved enough bytes to say something about the link.
    private var measured: (rate: Double, at: Date)?
    /// Less than this is dominated by latency, not by bandwidth.
    private static let meaningfulBytes: Int64 = 12_000

    public init() {}

    public func begin() -> UUID {
        let id = UUID()
        lock.lock()
        activeIDs.insert(id)
        lock.unlock()
        return id
    }

    public func add(_ bytes: Int, to id: UUID) {
        guard bytes > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        bytesReceived += Int64(bytes)
        let now = Date()
        events.append(Event(date: now, bytes: Int64(bytes)))
        prune(now)
        measure(now)
    }

    /// Records a transfer measured outside the transport (the image loader's own
    /// URLSession), so the link-speed estimate sees image traffic too. Without it the
    /// rate drops to 0 a moment after the last API call, while images keep loading.
    public func record(bytes: Int, over seconds: TimeInterval) {
        guard bytes > 0, seconds > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        let span = min(max(seconds, Self.minimumSpan), Self.window)
        bytesReceived += Int64(bytes)
        // `snapshot()` measures from the first event in the window: one empty event at
        // the start of the transfer, all the bytes at its end.
        events.append(Event(date: now.addingTimeInterval(-span), bytes: 0))
        events.append(Event(date: now, bytes: Int64(bytes)))
        prune(now)
        // The window is made for the live readout: a photo that took 6 s would count as
        // 1.5 s and make a weak link look four times faster. For decisions, divide by the
        // time the link was really busy (parallel downloads overlap, so merge them).
        transfers.append(Transfer(start: now.addingTimeInterval(-seconds), end: now, bytes: Int64(bytes)))
        transfers.removeAll { now.timeIntervalSince($0.end) > Self.transferMemory }
        let total = transfers.reduce(Int64(0)) { $0 + $1.bytes }
        guard total >= Self.meaningfulBytes else { return }
        var busy: TimeInterval = 0
        var coveredUntil = Date.distantPast
        for t in transfers.sorted(by: { $0.start < $1.start }) where t.end > coveredUntil {
            busy += t.end.timeIntervalSince(max(t.start, coveredUntil))
            coveredUntil = t.end
        }
        measured = (Double(total) / max(busy, 0.05), now)
    }

    private struct Transfer { let start: Date; let end: Date; let bytes: Int64 }
    private static let transferMemory: TimeInterval = 10
    private var transfers: [Transfer] = []

    /// The link speed of the last real transfer, for decisions ("can this link carry the
    /// full-size photo?"). `snapshot()` is a live readout that falls to 0 a moment after
    /// the traffic stops, which made every photo opened after a pause look like it was on
    /// a dead link. nil = nothing measured within `maxAge`.
    public func sustainedBytesPerSecond(maxAge: TimeInterval = 120) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let measured, Date().timeIntervalSince(measured.at) <= maxAge else { return nil }
        return measured.rate
    }

    public func end(_ id: UUID) {
        lock.lock()
        activeIDs.remove(id)
        lock.unlock()
    }

    public func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        prune(now)
        let rate = windowRate(now).rate
        return Snapshot(activeRequests: activeIDs.count, bytesReceived: bytesReceived, bytesPerSecond: rate)
    }

    /// "12 KB/s", "1.2 MB/s" — decimal units, which is what network graphs use.
    public static func formatRate(_ bps: Double) -> String {
        guard bps > 0 else { return "0 KB/s" }
        if bps >= 999_500 { return String(format: "%.1f MB/s", bps / 1_000_000) }
        if bps < 1_000 { return "\(Int(bps.rounded())) B/s" }
        return "\(Int((bps / 1_000).rounded())) KB/s"
    }

    /// Must be called with the lock held.
    private func windowRate(_ now: Date) -> (rate: Double, bytes: Int64) {
        let recent = events.reduce(Int64(0)) { $0 + $1.bytes }
        guard recent > 0, let first = events.first?.date else { return (0, 0) }
        let span = min(Self.window, max(Self.minimumSpan, now.timeIntervalSince(first)))
        return (Double(recent) / span, recent)
    }

    /// Must be called with the lock held.
    private func measure(_ now: Date) {
        // Pieces of an answer arrive in bursts, which says little about the link. Pictures
        // are timed from start to end: while there are recent ones, they decide.
        if let last = transfers.last, now.timeIntervalSince(last.end) <= Self.transferMemory { return }
        let (rate, bytes) = windowRate(now)
        if bytes >= Self.meaningfulBytes { measured = (rate, now) }
    }

    /// Must be called with the lock held.
    private func prune(_ now: Date) {
        events.removeAll { now.timeIntervalSince($0.date) > Self.window }
    }
}
