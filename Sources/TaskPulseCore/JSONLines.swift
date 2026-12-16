import Foundation

extension FileHandle {
    // Every reader read goes through here so the byte meters stay complete.
    func read(upToCount count: Int, counting total: inout UInt64) throws -> Data? {
        let data = try read(upToCount: count)
        total += UInt64(data?.count ?? 0)
        return data
    }
}

// Keeps only the uncommitted suffix. The offset counts bytes, including that suffix.
struct LineCursor {
    var offset: UInt64 = 0
    var partial = Data()
    /// Cumulative bytes returned by FileHandle reads; never reset.
    private(set) var bytesRead: UInt64 = 0

    mutating func read(_ file: FileHandle, through end: UInt64, line: (Data) -> Void) throws {
        try file.seek(toOffset: offset)
        while offset < end {
            let size = Int(min(end - offset, 128 * 1024))
            guard let chunk = try file.read(upToCount: size, counting: &bytesRead), !chunk.isEmpty else { break }
            offset += UInt64(chunk.count)
            var start = chunk.startIndex
            chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                guard let base = bytes.baseAddress else { return }
                while start < chunk.endIndex,
                      let match = memchr(base + start, 10, chunk.endIndex - start) {
                    let stop = base.distance(to: match)
                    if partial.isEmpty { line(chunk.subdata(in: start..<stop)) }
                    else {
                        partial.append(chunk[start..<stop])
                        line(partial)
                        partial = Data()
                    }
                    start = stop + 1
                }
            }
            partial.append(chunk[start...])
        }
    }
}

struct FileStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    private let size: off_t
    private let modified: timespec
    private let changed: timespec
    var modifiedAt: TimeInterval { Double(modified.tv_sec) + Double(modified.tv_nsec) / 1e9 }

    // Incremental readers compare identity; replaceable snapshots also need the exact revision.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.device == rhs.device && lhs.inode == rhs.inode }

    func matchesVersion(_ other: Self?) -> Bool {
        guard let other else { return false }
        return self == other && size == other.size
            && modified.tv_sec == other.modified.tv_sec && modified.tv_nsec == other.modified.tv_nsec
            && changed.tv_sec == other.changed.tv_sec && changed.tv_nsec == other.changed.tv_nsec
    }

    /// The extent and revision must come from the same fstat, even during a concurrent append.
    var length: UInt64 { UInt64(max(0, size)) }

    /// Growth is incremental. A new revision without growth invalidates even a cached
    /// partial line or a deferred reader whose offset is still zero.
    func needsReplay(after previous: Self?, consumed offset: UInt64) -> Bool {
        guard let previous, self == previous else { return true }
        return length < offset || (size <= previous.size && !matchesVersion(previous))
    }

    /// A failed open can still expose a truncation via stat. A chmod changes
    /// ctime by itself, so it cannot establish that the content was rewritten.
    func invalidated(at url: URL) -> Bool {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return false }
        let current = FileStamp(info)
        return current != self || current.size < size || (current.size == size &&
            (current.modified.tv_sec != modified.tv_sec || current.modified.tv_nsec != modified.tv_nsec))
    }

    init(_ file: FileHandle) throws {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else { throw POSIXError(.EIO) }
        self.init(info)
    }

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec
        changed = info.st_ctimespec
    }
}

public struct RolloutReader {
    private static let startMarker = Data(#""task_started""#.utf8)
    private static let newline = Data([10])
    public private(set) var state: ThreadState?
    private var stamp: FileStamp?
    private var cursor = LineCursor()
    private var deferred = false
    private var turnOffset: UInt64?
    /// Unlike a failed open, a failed replay disproves the previous cursor.
    private(set) var failedReplay = false
    public var offset: UInt64 { cursor.offset }
    /// Cumulative bytes read from rollout files by this reader, cold-start scans included; survives resets.
    public private(set) var bytesRead: UInt64 = 0
    public init() {}

    public mutating func update(from url: URL, expectedID: String? = nil, allowColdStart: Bool = true,
                                includingSubagents: Bool = true, onlySubagents: Bool = false) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let current = try FileStamp(file)
        let end = current.length
        func shouldRead(_ meta: ThreadMetadata) -> Bool {
            meta.isIncluded && (meta.isSubagent ? includingSubagents : !onlySubagents)
        }
        if current.needsReplay(after: stamp, consumed: offset) || state == nil
            || (deferred && state.map { shouldRead($0.meta) } == true) {
            // Lock loss only drains appends. Remember a pending reset even if the file
            // grows again before the next owner arrives.
            guard allowColdStart else { stamp = nil; return }
            let total = bytesRead
            self = RolloutReader()
            failedReplay = true
            bytesRead = total
            guard let line = try Self.readLine(file, from: 0, through: end, counting: &bytesRead) else { return }
            let header = try JSONDecoder().decode(MetadataLine.self, from: line)
            guard header.type == "session_meta" else { return }
            state = ThreadState(meta: header.payload)
            guard expectedID == nil || expectedID == header.payload.id else { return }
            deferred = !shouldRead(header.payload)
            if !deferred {
                cursor.offset = try Self.replayOffset(file, from: UInt64(line.count + 1), through: end,
                                                      counting: &bytesRead)
            }
        }
        guard let meta = state?.meta, expectedID == nil || expectedID == meta.id else { return }
        guard shouldRead(meta) else {
            deferred = true
            stamp = current
            failedReplay = false
            return
        }
        let decoder = JSONDecoder()
        let before = cursor.bytesRead
        defer { bytesRead += cursor.bytesRead - before }
        var lineStart = offset - UInt64(cursor.partial.count)
        try cursor.read(file, through: end) { data in
            defer { lineStart += UInt64(data.count + 1) }
            if let record = try? decoder.decode(RolloutRecord.self, from: data) {
                // A duplicate start preserves the current turn. A start after its end does not.
                if case let .start(id, _) = record.event, id != state?.turn?.id { turnOffset = lineStart }
                state?.consume(record, modifiedAt: current.modifiedAt)
            }
        }
        stamp = current
        failedReplay = false
    }

    /// On confirmation only, verify the two records the incremental reader relied on.
    /// An in-place rewrite that grew can otherwise look like a regular append.
    func confirmsTurn(of previous: Self, at url: URL) -> Bool {
        guard let stamp, !stamp.needsReplay(after: previous.stamp, consumed: previous.offset),
              offset == stamp.length, cursor.partial.isEmpty, let turn = state?.turn,
              let start = turnOffset, start == previous.turnOffset, start < offset,
              let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        let decoder = JSONDecoder()
        var bytes: UInt64 = 0
        guard let head = try? Self.readLine(file, from: 0, through: offset, counting: &bytes),
              let meta = try? decoder.decode(MetadataLine.self, from: head),
              meta.type == "session_meta", meta.payload.id == state?.meta.id, meta.payload.isIncluded,
              !meta.payload.isSubagent, meta.payload.isExec == state?.meta.isExec,
              let line = try? Self.readLine(file, from: start, through: offset, counting: &bytes),
              case let .start(id, time) = try? decoder.decode(RolloutEvent.self, from: line),
              id == turn.id, time == turn.startedAt else { return false }
        var info = stat()
        return stat(url.path, &info) == 0 && stamp.matchesVersion(FileStamp(info))
    }

    func canResume(at url: URL) -> Bool { stamp?.invalidated(at: url) == false }

    /// A main-thread header opened only to check for a subagent is not a held session.
    var tracksMainThread: Bool { !deferred && state?.meta.isSubagent == false }

    /// An unchanged file or its successfully drained suffix is evidence. A failed
    /// read may be retried, but a replaced or rewritten log must await a real lock.
    mutating func drain(_ url: URL, expectedID: String, afterGap: Bool) -> Bool {
        guard stamp != nil else { return false }
        // A partial read can already have consumed an end marker. Only commit
        // when the observed extent was reached, or when replay is required.
        var attempt = self
        defer { bytesRead = attempt.bytesRead }
        do {
            try attempt.update(from: url, expectedID: expectedID, allowColdStart: false)
            guard let end = attempt.stamp?.length else { stamp = nil; return false }
            guard end == attempt.offset else { return false }
            // After a gap, the tail alone cannot identify another turn's owner.
            if afterGap, let next = attempt.state?.turn, next.id != state?.turn?.id {
                stamp = nil
                return false
            }
            self = attempt
            return true
        } catch {
            if !canResume(at: url) { stamp = nil }
            return false
        }
    }

    private static func replayOffset(_ file: FileHandle, from first: UInt64, through end: UInt64,
                                     counting total: inout UInt64) throws -> UInt64 {
        guard let lastLF = try lastOffset(of: newline, in: file, from: first, before: end, counting: &total) else {
            return first
        }
        var before = lastLF
        let decoder = JSONDecoder()
        while let hit = try lastOffset(of: startMarker, in: file, from: first, before: before, counting: &total) {
            let previousLF = try lastOffset(of: newline, in: file, from: first, before: hit, counting: &total)
            let lineStart = previousLF.map { $0 + 1 } ?? first
            if let line = try readLine(file, from: lineStart, through: lastLF + 1, counting: &total),
               case .start = try? decoder.decode(RolloutEvent.self, from: line) { return lineStart }
            before = lineStart
        }
        // Keep an unfinished final record in the incremental cursor, even without an earlier turn.
        return lastLF + 1
    }

    static func lastOffset(of needle: Data, in file: FileHandle, from first: UInt64,
                           before limit: UInt64, counting total: inout UInt64) throws -> UInt64? {
        var end = limit
        while end - first >= UInt64(needle.count) {
            let size = min(end - first, 1024 * 1024)
            let start = end - size
            try file.seek(toOffset: start)
            guard let block = try file.read(upToCount: Int(size), counting: &total), block.count == Int(size) else {
                throw POSIXError(.EIO)
            }
            if let hit = block.range(of: needle, options: .backwards) {
                return start + UInt64(hit.lowerBound)
            }
            // Overlap so a marker split between two reads is still searchable.
            end = start + UInt64(needle.count - 1)
        }
        return nil
    }

    static func readLine(_ file: FileHandle, from start: UInt64, through end: UInt64,
                         counting total: inout UInt64) throws -> Data? {
        try file.seek(toOffset: start)
        var line = Data()
        while UInt64(line.count) < end - start {
            let count = Int(min(32 * 1024, end - start - UInt64(line.count)))
            guard let block = try file.read(upToCount: count, counting: &total), !block.isEmpty else { break }
            if let lf = block.firstIndex(of: 10) {
                line.append(block[..<lf])
                return line
            }
            line.append(block)
        }
        return nil
    }
}

public struct ThreadNames {
    public private(set) var titles = [String: String]()
    private var cursor = LineCursor()
    private var stamp: FileStamp?
    /// Cumulative bytes read from the index by this reader; survives resets.
    public private(set) var bytesRead: UInt64 = 0
    public init() {}

    public mutating func update(from url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let current = try FileStamp(file)
        let end = current.length
        if current.needsReplay(after: stamp, consumed: cursor.offset) {
            let total = bytesRead
            self = ThreadNames()
            bytesRead = total
        }
        struct Name: Decodable { let id: String; let thread_name: String }
        let decoder = JSONDecoder()
        let before = cursor.bytesRead
        defer { bytesRead += cursor.bytesRead - before }
        try cursor.read(file, through: end) { data in
            guard let entry = try? decoder.decode(Name.self, from: data) else { return }
            titles[entry.id] = entry.thread_name.trimmingCharacters(in: .whitespacesAndNewlines).nonempty
        }
        stamp = current
    }
}
