import Foundation

/// Per-process network throughput, read from the kernel's network statistics.
///
/// libproc has no per-process byte counters for sockets: `proc_pid_rusage` counts disk
/// I/O only, and a socket's `proc_pidfdinfo` reports buffer occupancy rather than
/// totals. The kernel does keep per-socket byte counts for `nettop`, and
/// NetworkStatistics.framework is how `nettop` reads them. It is private, so it is
/// resolved with `dlopen` and every entry point is checked: if any is missing the meter
/// reports nothing, and the rows show a dash instead of a guessed zero. Like `nettop`,
/// it needs no entitlement or root, and it sees every process, not just this user's.
///
/// Measured on an M-series Mac with about 230 open sockets: one counts query takes
/// under a millisecond. The manager also receives a message for every socket opened or
/// closed, so it exists only while the panel is open: `stop()` destroys it.
///
/// Concurrency: `start`, `read` and `stop` run on the caller's serial queue. The
/// framework calls back on `callbackQueue`, and the accumulated state below is touched
/// only there.
final class ProcessNetworkMeter {
    struct Rate: Equatable {
        var receiveBytesPerSecond: Double
        var sendBytesPerSecond: Double
    }

    private typealias SourceAddedBlock = @convention(block) (OpaquePointer, UnsafeMutableRawPointer?) -> Void
    private typealias DictionaryBlock = @convention(block) (CFDictionary) -> Void
    private typealias VoidBlock = @convention(block) () -> Void

    private typealias CreateFn = @convention(c) (CFAllocator?, DispatchQueue, @escaping SourceAddedBlock) -> OpaquePointer?
    private typealias ManagerFn = @convention(c) (OpaquePointer) -> Int32
    private typealias DestroyFn = @convention(c) (OpaquePointer) -> Void
    private typealias QueryFn = @convention(c) (OpaquePointer, VoidBlock?) -> Void
    private typealias SourceDictionaryFn = @convention(c) (OpaquePointer, @escaping DictionaryBlock) -> Void
    private typealias SourceVoidFn = @convention(c) (OpaquePointer, @escaping VoidBlock) -> Void
    private typealias SourceQueryFn = @convention(c) (OpaquePointer) -> Void

    private struct API {
        let create: CreateFn
        let addAllTCP: ManagerFn
        let addAllUDP: ManagerFn
        let destroy: DestroyFn
        let queryAll: QueryFn
        let setCountsBlock: SourceDictionaryFn
        let setRemovedBlock: SourceVoidFn
        let queryDescription: SourceQueryFn
        let pidKey: CFString
        let startKey: CFString
        /// Physical interfaces only, the same set the Network module totals: loopback
        /// would credit local IPC as network traffic, and a tunnel's bytes would be
        /// counted twice, once for the app and again for the VPN carrying them.
        let receiveKeys: [CFString]
        let sendKeys: [CFString]

        static func load() -> API? {
            guard let handle = dlopen(
                "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics",
                RTLD_LAZY) else { return nil }
            func fn<T>(_ name: String, as: T.Type) -> T? {
                dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
            }
            func key(_ name: String) -> CFString? {
                dlsym(handle, name)?.assumingMemoryBound(to: CFString?.self).pointee
            }
            guard let create = fn("NStatManagerCreate", as: CreateFn.self),
                  let addAllTCP = fn("NStatManagerAddAllTCP", as: ManagerFn.self),
                  let addAllUDP = fn("NStatManagerAddAllUDP", as: ManagerFn.self),
                  let destroy = fn("NStatManagerDestroy", as: DestroyFn.self),
                  let queryAll = fn("NStatManagerQueryAllSources", as: QueryFn.self),
                  let setCountsBlock = fn("NStatSourceSetCountsBlock", as: SourceDictionaryFn.self),
                  let setRemovedBlock = fn("NStatSourceSetRemovedBlock", as: SourceVoidFn.self),
                  let queryDescription = fn("NStatSourceQueryDescription", as: SourceQueryFn.self),
                  let pidKey = key("kNStatSrcKeyPID"),
                  let startKey = key("kNStatSrcKeyStartAbsoluteTime"),
                  let rxWiFi = key("kNStatSrcKeyRxWiFiBytes"),
                  let rxWired = key("kNStatSrcKeyRxWiredBytes"),
                  let rxCellular = key("kNStatSrcKeyRxCellularBytes"),
                  let txWiFi = key("kNStatSrcKeyTxWiFiBytes"),
                  let txWired = key("kNStatSrcKeyTxWiredBytes"),
                  let txCellular = key("kNStatSrcKeyTxCellularBytes")
            else { return nil }
            return API(create: create, addAllTCP: addAllTCP, addAllUDP: addAllUDP,
                       destroy: destroy, queryAll: queryAll, setCountsBlock: setCountsBlock,
                       setRemovedBlock: setRemovedBlock, queryDescription: queryDescription,
                       pidKey: pidKey, startKey: startKey,
                       receiveKeys: [rxWiFi, rxWired, rxCellular],
                       sendKeys: [txWiFi, txWired, txCellular])
        }
    }

    /// One socket's cumulative counters as of the last counts reply.
    private struct SocketCounters {
        var received: UInt64
        var sent: UInt64
    }

    /// Resolved once per process: the framework does not change under a running app.
    private static let api = API.load()

    private let callbackQueue = DispatchQueue(label: "com.airstat.network-meter", qos: .utility)
    private var manager: OpaquePointer?
    private var lastRead: ContinuousClock.Instant?

    // Callback-queue state.
    private var sockets: [OpaquePointer: SocketCounters] = [:]
    private var pending: [pid_t: (received: UInt64, sent: UInt64)] = [:]
    /// Mach time at which the interval being accumulated began; nil until the first
    /// query has baselined. A socket first reported mid-interval is credited with its
    /// whole total only if it was opened inside the interval: the subscription
    /// enumerates existing sockets asynchronously, so an old socket can surface after
    /// the baseline, and its lifetime total is not this interval's traffic.
    private var intervalStart: UInt64?

    static var isAvailable: Bool { api != nil }

    deinit {
        // Not `stop()`: that hands `self` to the callback queue, which a deinit must
        // not do. The manager owns the only strong references to the blocks.
        if let manager { Self.api?.destroy(manager) }
    }

    var isRunning: Bool { manager != nil }

    /// Returns false when the framework is unavailable or will not create a manager.
    @discardableResult
    func start() -> Bool {
        guard manager == nil else { return true }
        guard let api = Self.api else { return false }
        callbackQueue.sync {
            sockets.removeAll()
            pending.removeAll()
            intervalStart = nil
        }
        let added: SourceAddedBlock = { [weak self] source, _ in
            self?.watch(source, api: api)
        }
        guard let created = api.create(kCFAllocatorDefault, callbackQueue, added) else { return false }
        // The return values are undocumented, so success is judged by the first
        // query answering rather than by these.
        _ = api.addAllTCP(created)
        _ = api.addAllUDP(created)
        manager = created
        lastRead = nil
        return true
    }

    func stop() {
        guard let manager, let api = Self.api else { return }
        api.destroy(manager)
        self.manager = nil
        lastRead = nil
        // Destroy is asynchronous with respect to callbacks already queued; clearing
        // on the same queue orders the reset after them.
        callbackQueue.async { [self] in
            sockets.removeAll()
            pending.removeAll()
            intervalStart = nil
        }
    }

    /// Rates since the previous read, keyed by pid. Nil on the first read after
    /// `start`, which only establishes the baseline, and when the query times out.
    func read() -> [pid_t: Rate]? {
        guard let manager, let api = Self.api else { return nil }
        let issuedAt = mach_absolute_time()
        let done = DispatchSemaphore(value: 0)
        api.queryAll(manager) { done.signal() }
        // The reply normally lands in about a millisecond. A query that never answers
        // must not stall the sampling queue, and a partial interval is not a rate.
        guard done.wait(timeout: .now() + .milliseconds(250)) == .success else {
            lastRead = nil
            callbackQueue.sync {
                pending.removeAll()
                intervalStart = nil
            }
            return nil
        }

        let now = Monotonic.now
        let totals: [pid_t: (received: UInt64, sent: UInt64)] = callbackQueue.sync {
            defer {
                pending.removeAll(keepingCapacity: true)
                intervalStart = issuedAt
            }
            return pending
        }
        defer { lastRead = now }
        guard let lastRead else { return nil }
        let elapsed = Monotonic.seconds(since: lastRead)
        guard elapsed > 0.001 else { return nil }
        return totals.mapValues {
            Rate(receiveBytesPerSecond: Double($0.received) / elapsed,
                 sendBytesPerSecond: Double($0.sent) / elapsed)
        }
    }

    // MARK: Callback queue

    private func watch(_ source: OpaquePointer, api: API) {
        api.setCountsBlock(source) { [weak self] counts in
            self?.record(source, counts: counts, api: api)
        }
        api.setRemovedBlock(source) { [weak self] in
            // The bytes a socket moved between the last query and its closing are
            // lost: the framework reports removal, not final counts. Over a 2 s
            // interval that is the tail of short requests, not sustained transfers.
            self?.sockets[source] = nil
        }
        // Counts replies carry the owning pid only once the source has been described.
        api.queryDescription(source)
    }

    private func record(_ source: OpaquePointer, counts: CFDictionary, api: API) {
        let dictionary = counts as NSDictionary
        func total(_ keys: [CFString]) -> UInt64? {
            var sum: UInt64 = 0
            for key in keys {
                guard let value = (dictionary[key] as? NSNumber)?.uint64Value else { return nil }
                sum &+= value
            }
            return sum
        }
        guard let received = total(api.receiveKeys), let sent = total(api.sendKeys) else { return }
        let pid = (dictionary[api.pidKey] as? NSNumber)?.int32Value ?? 0

        let previous = sockets[source]
        sockets[source] = SocketCounters(received: received, sent: sent)

        let receivedDelta: UInt64
        let sentDelta: UInt64
        if let previous {
            // Counters only grow for the life of a socket; a smaller reading means
            // the source was recycled, and the difference would be nonsense.
            guard received >= previous.received, sent >= previous.sent else { return }
            receivedDelta = received - previous.received
            sentDelta = sent - previous.sent
        } else if let intervalStart,
                  let opened = (dictionary[api.startKey] as? NSNumber)?.uint64Value,
                  opened >= intervalStart {
            receivedDelta = received
            sentDelta = sent
        } else {
            return
        }
        // A socket whose description has not arrived yet has no owner to credit. Its
        // counters are still recorded above, so the next interval differences cleanly.
        guard pid > 0, receivedDelta > 0 || sentDelta > 0 else { return }
        var entry = pending[pid] ?? (0, 0)
        entry.received &+= receivedDelta
        entry.sent &+= sentDelta
        pending[pid] = entry
    }
}
