#if canImport(Android)
    import Android
#endif
import Dispatch
import Foundation
import SMB2
import SMB2.Raw

// Requests that share the connection instead of waiting for each other: positional reads and writes, and stats.
//
// Consecutive overlapped requests join one batch, a single block on the context queue that sends them as SMB credits
// allow and resumes each caller as soon as its own reply arrives. Requests that arrive while the batch runs join it, so
// a caller that keeps asking for the next block keeps several in flight. Any other operation closes the batch to
// newcomers, and runs once the requests already in it have finished: operations never overtake each other.

extension Bridge {
    // MARK: - Requests

    /// A request of an ``OverlappedBatch``. Confined to the context queue, except for its cancellation signal.
    protocol OverlappedRequest: AnyObject, Sendable {
        /// Whether the caller has its answer.
        var isResolved: Bool { get }
        /// Whether the caller stopped waiting. Always `false` for a request that must be seen through.
        var isWithdrawn: Bool { get }
        /// The SMB credits the request takes on `context`.
        func creditCharge(context: Context) -> Int
        /// Queues the request's PDUs.
        func submit(context: Context) throws
        /// Answers the caller with an error, unless it already has an answer.
        func fail(_ error: any Error)
        /// Answers the caller of a request that found its context destroyed.
        func failWithClosedContext()
        /// Makes `error` the answer, whatever libsmb2 reports from now on.
        func overrideAnswer(with error: any Error)
    }

    /// An ``OverlappedRequest`` with an answer of type `Value`.
    final class OverlappedCall<Value: Sendable>: OverlappedRequest, @unchecked Sendable {
        typealias Submit = @Sendable (Context, OverlappedCall<Value>) throws -> Void

        private let byteCount: Int
        private let pduCount: Int
        private let signal: CancellationSignal?
        private let assertsOnMisuse: Bool
        private let submitBody: Submit
        private var continuation: CheckedContinuation<Value, any Error>?
        private var overridingError: any Error?

        init(
            byteCount: Int,
            pduCount: Int,
            signal: CancellationSignal?,
            assertsOnMisuse: Bool,
            continuation: CheckedContinuation<Value, any Error>,
            submit: @escaping Submit
        ) {
            self.byteCount = byteCount
            self.pduCount = pduCount
            self.signal = signal
            self.assertsOnMisuse = assertsOnMisuse
            self.continuation = continuation
            submitBody = submit
        }

        var isResolved: Bool {
            continuation == nil
        }

        var isWithdrawn: Bool {
            signal?.isCancelled == true
        }

        func creditCharge(context: Context) -> Int {
            max(pduCount, context.creditCharge(byteCount: byteCount))
        }

        func submit(context: Context) throws {
            try submitBody(context, self)
        }

        func resolve(_ result: Result<Value, any Error>) {
            guard let continuation else { return }
            self.continuation = nil
            if let overridingError {
                continuation.resume(throwing: overridingError)
            }
            else {
                continuation.resume(with: result)
            }
        }

        func fail(_ error: any Error) {
            resolve(.failure(error))
        }

        func failWithClosedContext() {
            smbMisuseAssertion(.clientUsedAfterClosing, asserts: assertsOnMisuse)
            fail(SMBMisuseError.clientUsedAfterClosing)
        }

        func overrideAnswer(with error: any Error) {
            overridingError = error
        }
    }

    /// Runs a request that may overlap its neighbours.
    ///
    /// - Parameters:
    ///   - byteCount: The payload the request carries, which decides its credits.
    ///   - pduCount: The commands the request sends.
    ///   - isWithdrawable: Whether cancelling the task ends the wait at once. The request itself is not taken back: its
    /// late reply is ignored. Pass `false` for anything that changes the server.
    ///   - submit: Queues the PDUs on the context queue. Their callback answers the call.
    private static func performOverlapped<Value: Sendable>(
        context: Context,
        byteCount: Int = 0,
        pduCount: Int = 1,
        isWithdrawable: Bool,
        submit: @escaping OverlappedCall<Value>.Submit
    ) async throws -> Value {
        let assertsOnMisuse = SMBMisuseScope.assertsOnMisuse
        let signal = isWithdrawable ? CancellationSignal() : nil
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                context.enqueueOverlapped(OverlappedCall(
                    byteCount: byteCount,
                    pduCount: pduCount,
                    signal: signal,
                    assertsOnMisuse: assertsOnMisuse,
                    continuation: continuation,
                    submit: submit
                ))
            }
        } onCancel: {
            signal?.cancel()
        }
    }

    // MARK: - Batches

    /// Consecutive overlapped requests served by one block on the context queue.
    final class OverlappedBatch: @unchecked Sendable {
        /// Requests not picked up by the running block yet. Guarded by the context's batch lock.
        fileprivate(set) var arrivals: [any OverlappedRequest]

        init(_ first: any OverlappedRequest) {
            arrivals = [first]
        }

        fileprivate func append(_ request: any OverlappedRequest) {
            arrivals.append(request)
        }
    }

    /// How long a batch waits for the connection before it looks for new and withdrawn requests. Replies end the wait.
    private static let overlappedPollMilliseconds: Int32 = 5

    /// Serves a batch until every request in it, including those that join meanwhile, has its answer. Must run on the
    /// context queue.
    ///
    /// The command timeout counts from the last time the connection made progress, not from when each request was
    /// queued: a request legitimately waits behind the payload of those ahead of it.
    fileprivate static func serve(_ batch: OverlappedBatch, context: Context) {
        guard context.isAlive else {
            while let request = context.takeArrivals(of: batch) {
                request.forEach { $0.failWithClosedContext() }
            }
            return
        }
        context.clearError()

        let timeout = UInt64(max(context.commandTimeoutSeconds, 0)) * 1_000_000_000
        var lastProgress = DispatchTime.now().uptimeNanoseconds
        var waiting: [any OverlappedRequest] = []
        var active: [any OverlappedRequest] = []

        while true {
            if let arrivals = context.takeArrivals(of: batch, closingWhenEmpty: waiting.isEmpty && active.isEmpty) {
                waiting += arrivals
            }
            else if waiting.isEmpty, active.isEmpty {
                return
            }

            for request in waiting + active where request.isWithdrawn {
                request.fail(CancellationError())
            }
            waiting.removeAll(where: \.isResolved)
            active.removeAll(where: \.isResolved)

            // Without enough credits a request waits for the replies of those ahead of it, which grant new ones. With
            // none ahead it goes anyway, shortened to the credits there are.
            while let next = waiting.first,
                  active.isEmpty || context.availableCredits >= next.creditCharge(context: context) {
                waiting.removeFirst()
                if active.isEmpty {
                    lastProgress = DispatchTime.now().uptimeNanoseconds
                }
                do {
                    try context.queueWithoutTimeout { try next.submit(context: context) }
                    active.append(next)
                }
                catch {
                    next.fail(error)
                }
            }
            guard !active.isEmpty else { continue }

            do {
                let revents = try waitForConnectionEvents(
                    context: context,
                    timeoutMilliseconds: overlappedPollMilliseconds,
                    failureMessage: "poll failed while waiting for SMB2 operation"
                )
                if revents != 0 {
                    lastProgress = DispatchTime.now().uptimeNanoseconds
                }
                if smb2_service(context.raw, revents) < 0 {
                    throw SMBError.fromBridge(context, operation: "smb2_service")
                }
            }
            catch {
                // The connection is gone. Everyone learns why, also those whose request was never sent, and only once
                // the context is dead, so nobody retries on it.
                for request in active {
                    request.overrideAnswer(with: error)
                }
                _destroyContext(context: context)
                (active + waiting).forEach { $0.fail(error) }
                while let arrivals = context.takeArrivals(of: batch) {
                    arrivals.forEach { $0.fail(error) }
                }
                return
            }

            active.removeAll(where: \.isResolved)
            if timeout > 0, !active.isEmpty, DispatchTime.now().uptimeNanoseconds - lastProgress >= timeout {
                context.expireRequestsWithoutTimeout()
                // A reply already being received cannot be expired; its late end is ignored.
                active.forEach { $0.fail(overlappedError(status: SMBStatus.ioTimeout, operation: "smb2_service")) }
                active.removeAll()
                context.clearError()
            }
        }
    }

    /// Waits for the replies of withdrawn reads, which are still on their way and hold credits. Must run on the context
    /// queue, before an operation that runs alone.
    ///
    /// libsmb2 times such an operation from the moment it is queued, and shortens a read or write to the credits it
    /// has:
    /// with none, it would send an empty read, whose answer looks like the end of the file.
    static func settleWithdrawnRequests(context: Context) throws {
        guard context.hasRequestsWithoutTimeout else { return }
        let timeout = UInt64(max(context.commandTimeoutSeconds, 0)) * 1_000_000_000
        var lastProgress = DispatchTime.now().uptimeNanoseconds
        do {
            while context.hasRequestsWithoutTimeout {
                let revents = try waitForConnectionEvents(
                    context: context,
                    timeoutMilliseconds: 1000,
                    failureMessage: "poll failed while waiting for SMB2 operation"
                )
                if smb2_service(context.raw, revents) < 0 {
                    throw SMBError.fromBridge(context, operation: "smb2_service")
                }
                let now = DispatchTime.now().uptimeNanoseconds
                if revents != 0 {
                    lastProgress = now
                }
                else if timeout > 0, now - lastProgress >= timeout {
                    context.expireRequestsWithoutTimeout()
                    return
                }
            }
        }
        catch {
            _destroyContext(context: context)
            throw error
        }
    }

    /// The error of a raw command that ended with `status`.
    private static func overlappedError(status: SMBStatus, operation: String) -> SMBError {
        let name = nterror_to_str(status.rawValue).map(String.init(cString:)) ?? ""
        let code = String(status.rawValue, radix: 16)
        return .ntStatus(
            status,
            posixCode: nil,
            operation: operation,
            message: "Request failed with (0x\(code)) \(name)"
        )
    }

    // MARK: - Positional Reads and Writes

    /// Owns the buffer of a read or write until its callback runs, however long after the caller stopped waiting.
    private final class TransferState<Value: Sendable> {
        let call: OverlappedCall<Value>
        let operation: String
        let buffer: UnsafeMutablePointer<UInt8>
        var count: Int

        init(call: OverlappedCall<Value>, operation: String, count: Int) {
            self.call = call
            self.operation = operation
            self.count = count
            buffer = .allocate(capacity: count)
        }

        deinit {
            buffer.deallocate()
        }
    }

    // The callback of a raw command runs exactly once, also when the request expires or the context is destroyed, so it
    // is the one that releases the state.

    private static let preadCallback: smb2_command_cb = { _, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<TransferState<Data>>.fromOpaque(callbackData).takeRetainedValue()
        guard !state.call.isResolved else { return }
        let ntStatus = SMBStatus(rawValue: UInt32(bitPattern: status))
        if status == SMB2_STATUS_SUCCESS, let commandData {
            let length = Int(clamping: commandData.assumingMemoryBound(to: smb2_read_reply.self).pointee.data_length)
            guard length <= state.count else {
                state.call.fail(SMBError.unknown(
                    operation: state.operation,
                    message: "Server returned more bytes than requested"
                ))
                return
            }
            state.call.resolve(.success(Data(bytes: state.buffer, count: length)))
        }
        else if ntStatus == .endOfFile {
            state.call.resolve(.success(Data()))
        }
        else {
            state.call.fail(overlappedError(status: ntStatus, operation: state.operation))
        }
    }

    private static let pwriteCallback: smb2_command_cb = { _, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<TransferState<Int>>.fromOpaque(callbackData).takeRetainedValue()
        guard status == SMB2_STATUS_SUCCESS, let commandData else {
            let ntStatus = SMBStatus(rawValue: UInt32(bitPattern: status))
            state.call.fail(overlappedError(status: ntStatus, operation: state.operation))
            return
        }
        let written = Int(clamping: commandData.assumingMemoryBound(to: smb2_write_reply.self).pointee.count)
        guard written <= state.count else {
            state.call.fail(SMBError.unknown(
                operation: state.operation,
                message: "Server accepted more bytes than provided"
            ))
            return
        }
        state.call.resolve(.success(written))
    }

    private static func fileID(of file: FileHandle, context: Context) throws -> smb2_file_id {
        guard let fileID = try smb2_get_file_id(file.requireRaw()) else {
            throw SMBError.fromBridge(context, operation: "smb2_get_file_id")
        }
        return fileID.pointee
    }

    /// Reads up to `count` bytes from a file at an explicit offset, without using or moving the handle's own offset.
    ///
    /// Reads requested together overlap. Cancelling the task ends the wait at once.
    ///
    /// - Returns: The bytes read. An empty value indicates end of file; fewer than `count` do not.
    static func read(context: Context, file: FileHandle, count: Int, offset: FileOffset) async throws -> Data {
        let operation = "smb2_pread"
        _ = try count.asUInt32(operation: operation)
        return try await performOverlapped(
            context: context,
            byteCount: count,
            isWithdrawable: true
        ) { context, call in
            var request = smb2_read_request()
            request.file_id = try fileID(of: file, context: context)
            guard count > 0 else {
                call.resolve(.success(Data()))
                return
            }
            let length = min(count, context.payloadLimit)
            let state = TransferState(call: call, operation: operation, count: length)
            request.length = UInt32(length)
            request.offset = offset
            request.buf = state.buffer
            let callbackData = Unmanaged.passRetained(state).toOpaque()
            guard let pdu = smb2_cmd_read_async(context.raw, &request, preadCallback, callbackData) else {
                Unmanaged<TransferState<Data>>.fromOpaque(callbackData).release()
                throw SMBError.fromBridge(context, operation: operation)
            }
            smb2_queue_pdu(context.raw, pdu)
        }
    }

    /// Writes bytes to a file at an explicit offset, without using or moving the handle's own offset.
    ///
    /// Writes requested together overlap, and the server may carry them out in any order. Cancelling the task does not
    /// end the wait, so nothing reaches the file after this returns.
    ///
    /// - Returns: The number of bytes the server accepted, which may be fewer than `data.count`.
    static func write(context: Context, file: FileHandle, data: Data, offset: FileOffset) async throws -> Int {
        let operation = "smb2_pwrite"
        _ = try data.count.asUInt32(operation: operation)
        return try await performOverlapped(
            context: context,
            byteCount: data.count,
            isWithdrawable: false
        ) { context, call in
            var request = smb2_write_request()
            request.file_id = try fileID(of: file, context: context)
            guard !data.isEmpty else {
                call.resolve(.success(0))
                return
            }
            let length = min(data.count, context.payloadLimit)
            let state = TransferState(call: call, operation: operation, count: length)
            data.copyBytes(to: state.buffer, count: length)
            request.length = UInt32(length)
            request.offset = offset
            request.buf = UnsafePointer(state.buffer)
            let callbackData = Unmanaged.passRetained(state).toOpaque()
            guard let pdu = smb2_cmd_write_async(context.raw, &request, 0, pwriteCallback, callbackData) else {
                Unmanaged<TransferState<Int>>.fromOpaque(callbackData).release()
                throw SMBError.fromBridge(context, operation: operation)
            }
            // libsmb2 shortens a request the negotiated dialect cannot carry whole.
            state.count = Int(request.length)
            smb2_queue_pdu(context.raw, pdu)
        }
    }

    // MARK: - File Statistics

    private final class StatState {
        let call: OverlappedCall<Stat>
        let context: Context
        let operation: String
        let pointer = UnsafeMutablePointer<smb2_stat_64>.allocate(capacity: 1)

        init(call: OverlappedCall<Stat>, context: Context, operation: String) {
            self.call = call
            self.context = context
            self.operation = operation
            pointer.initialize(to: smb2_stat_64())
        }

        deinit {
            pointer.deallocate()
        }
    }

    private static let overlappedStatCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<StatState>.fromOpaque(callbackData).takeRetainedValue()
        guard status == 0 else {
            // libsmb2 has just recorded this failure on the context; the next one must not find it there.
            state.call.fail(SMBError.fromBridge(state.context, operation: state.operation, status: status))
            state.context.clearError()
            return
        }
        state.call.resolve(.success(Stat(state.pointer.pointee)))
    }

    private static func submitStat(
        context: Context,
        call: OverlappedCall<Stat>,
        operation: String,
        _ body: (UnsafeMutablePointer<smb2_stat_64>, UnsafeMutableRawPointer) -> Int32
    ) throws {
        let state = StatState(call: call, context: context, operation: operation)
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        let status = body(state.pointer, callbackData)
        guard status == 0 else {
            Unmanaged<StatState>.fromOpaque(callbackData).release()
            defer { context.clearError() }
            throw SMBError.fromBridge(context, operation: operation, status: status)
        }
    }

    /// Returns file statistics for an open file handle. Stats requested together overlap.
    static func fileStatistics(context: Context, file: FileHandle) async throws -> Stat {
        try await performOverlapped(context: context, pduCount: 2, isWithdrawable: false) { context, call in
            let raw = try file.requireRaw()
            try submitStat(context: context, call: call, operation: "smb2_fstat") {
                smb2_fstat_async(context.raw, raw, $0, overlappedStatCallback, $1)
            }
        }
    }

    /// Returns file statistics for a path. Stats requested together overlap.
    static func fileStatistics(context: Context, path: String) async throws -> Stat {
        try await performOverlapped(context: context, pduCount: 4, isWithdrawable: false) { context, call in
            try submitStat(context: context, call: call, operation: "smb2_stat") { pointer, data in
                path.withCString { smb2_stat_async(context.raw, $0, pointer, overlappedStatCallback, data) }
            }
        }
    }
}

// MARK: - Context Support

extension Bridge.Context {
    /// Enqueues an operation that runs alone. Closes the open batch, so later overlapped requests stay behind it.
    func enqueue(_ body: @escaping @Sendable () -> Void) {
        protectedOpenBatch.withLock { batch in
            batch = nil
            queue.async(execute: body)
        }
    }

    /// Adds a request to the open batch, or starts a new one.
    func enqueueOverlapped(_ request: any Bridge.OverlappedRequest) {
        protectedOpenBatch.withLock { open in
            if let open {
                open.append(request)
                return
            }
            let batch = Bridge.OverlappedBatch(request)
            open = batch
            queue.async { Bridge.serve(batch, context: self) }
        }
    }

    /// Whether a batch is open: running, or next to run with nothing behind it. Its loop services the connection.
    var hasOpenBatch: Bool {
        protectedOpenBatch.withLock { $0 != nil }
    }

    /// Takes the requests that joined `batch`, or returns `nil` when there are none. In that case, `closingWhenEmpty`
    /// also closes the batch, so that no request can join one that is about to end.
    fileprivate func takeArrivals(
        of batch: Bridge.OverlappedBatch,
        closingWhenEmpty: Bool = true
    ) -> [any Bridge.OverlappedRequest]? {
        protectedOpenBatch.withLock { open in
            guard batch.arrivals.isEmpty else {
                defer { batch.arrivals = [] }
                return batch.arrivals
            }
            if closingWhenEmpty, open === batch {
                open = nil
            }
            return nil
        }
    }

    /// The bytes one credit pays for (MS-SMB2 3.1.5.2).
    private static let bytesPerCredit = 65536

    /// The credits a payload of `byteCount` bytes takes.
    fileprivate func creditCharge(byteCount: Int) -> Int {
        guard raw.pointee.supports_multi_credit != 0, byteCount > 0 else { return 1 }
        return (byteCount - 1) / Self.bytesPerCredit + 1
    }

    /// The credits left once everything queued has been sent.
    var availableCredits: Int {
        // SMB 2.0.2 has no credit charge on the wire; each request takes one.
        let implicitCharge = raw.pointee.dialect <= UInt16(SMB2_VERSION_0202.rawValue) ? 1 : 0
        var credits = Int(raw.pointee.credits)
        forEachPDU(in: raw.pointee.outqueue) { pdu in
            credits -= Int(pdu.pointee.header.credit_charge) + implicitCharge
        }
        return credits
    }

    /// The largest payload the available credits pay for.
    fileprivate var payloadLimit: Int {
        max(availableCredits, 1) * Self.bytesPerCredit
    }

    /// The timeout of a request that `serve(_:context:)` times itself. libsmb2 never reaches it.
    private static let untimed = time_t.max

    /// Runs `body`, which queues PDUs, keeping libsmb2 from timing them.
    fileprivate func queueWithoutTimeout(_ body: () throws -> Void) throws {
        let timeout = raw.pointee.timeout
        raw.pointee.timeout = 0
        var last = raw.pointee.outqueue
        while let next = last?.pointee.next {
            last = next
        }
        defer {
            raw.pointee.timeout = timeout
            forEachPDU(in: last == nil ? raw.pointee.outqueue : last?.pointee.next) {
                $0.pointee.timeout = Self.untimed
            }
        }
        try body()
    }

    /// Whether a request queued by `queueWithoutTimeout(_:)` has not been answered in full.
    fileprivate var hasRequestsWithoutTimeout: Bool {
        if let receiving = raw.pointee.pdu, receiving.pointee.timeout == Self.untimed {
            return true
        }
        var found = false
        for queue in [raw.pointee.outqueue, raw.pointee.waitqueue] {
            forEachPDU(in: queue) { found = found || $0.pointee.timeout == Self.untimed }
        }
        return found
    }

    /// Completes every request queued by `queueWithoutTimeout(_:)` with `STATUS_IO_TIMEOUT`, as libsmb2 does with a
    /// request that reaches its timeout. One that is partly sent stays, or the server would lose track of the stream.
    fileprivate func expireRequestsWithoutTimeout() {
        for queue in [raw.pointee.outqueue, raw.pointee.waitqueue] {
            forEachPDU(in: queue) { pdu in
                if pdu.pointee.timeout == Self.untimed,
                   pdu.pointee.out.num_done == 0 || queue == raw.pointee.waitqueue {
                    pdu.pointee.timeout = 1
                }
            }
        }
        smb2_timeout_pdus(raw)
    }

    /// Visits the PDUs of a libsmb2 queue, including the members of compounds not sent yet.
    private func forEachPDU(
        in queue: UnsafeMutablePointer<smb2_pdu>?,
        _ body: (UnsafeMutablePointer<smb2_pdu>) -> Void
    ) {
        var head = queue
        while let pdu = head {
            head = pdu.pointee.next
            var member: UnsafeMutablePointer<smb2_pdu>? = pdu
            while let current = member {
                member = current.pointee.next_compound
                body(current)
            }
        }
    }
}
