import Darwin
import Foundation

/// Keep only small, parsed values. Identity and nanosecond timestamps matter
/// when a CLI rotates a file or rewrites the last event without changing size.
final class TranscriptCache<Value: Sendable>: @unchecked Sendable {
    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified, changed: timespec

        init?(_ path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec
            changed = info.st_ctimespec
        }

        static func == (a: Stamp, b: Stamp) -> Bool {
            a.device == b.device && a.inode == b.inode && a.size == b.size &&
            a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec &&
            a.changed.tv_sec == b.changed.tv_sec && a.changed.tv_nsec == b.changed.tv_nsec
        }
    }

    private let lock = NSLock()
    private let capacity: Int
    private var entries: [String: (stamp: Stamp, value: Value, used: UInt64)] = [:]
    private var tick: UInt64 = 0

    init(capacity: Int) { self.capacity = capacity }

    func value(for file: URL, load: () -> Value?) -> Value? {
        let path = file.path
        guard let before = Stamp(path) else { return nil }
        if let hit = lock.withLock({ () -> Value? in
            guard let entry = entries[path], entry.stamp == before else { return nil }
            tick &+= 1
            entries[path]?.used = tick
            return entry.value
        }) { return hit }

        // Never hold the lock over I/O, or memoise a failed or racing read.
        guard let result = load() else { return nil }
        guard Stamp(path) == before else { return result }
        lock.withLock {
            if entries.count >= capacity, entries[path] == nil,
               let oldest = entries.min(by: { $0.value.used < $1.value.used }) {
                entries.removeValue(forKey: oldest.key)
            }
            tick &+= 1
            entries[path] = (before, result, tick)
        }
        return result
    }
}
