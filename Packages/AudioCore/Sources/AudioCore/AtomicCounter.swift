import CAtomics

/// A 64-bit counter readable and writable from any thread (including the real-time one) without locks.
public final class AtomicCounter: @unchecked Sendable {
    private let storage: UnsafeMutablePointer<catomic_int64>

    public init(_ value: Int64 = 0) {
        storage = .allocate(capacity: 1)
        catomic_int64_init(storage, value)
    }

    deinit { storage.deallocate() }

    public var value: Int64 { catomic_int64_load_acquire(storage) }

    public func store(_ value: Int64) { catomic_int64_store_release(storage, value) }

    @discardableResult
    public func add(_ delta: Int64) -> Int64 { catomic_int64_fetch_add(storage, delta) + delta }

    /// Stores `value` and returns the previous one, atomically.
    public func exchange(_ value: Int64) -> Int64 { catomic_int64_exchange(storage, value) }
}
