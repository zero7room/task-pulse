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
    let modifiedAt: TimeInterval
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.device == rhs.device && lhs.inode == rhs.inode }

    init(_ file: FileHandle) throws {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else { throw POSIXError(.EIO) }
        modifiedAt = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        device = info.st_dev
        inode = info.st_ino
    }
}

public struct RolloutReader {
    private static let startMarker = Data(#""task_started""#.utf8)
    private static let newline = Data([10])
    public private(set) var state: ThreadState?
    private var stamp: FileStamp?
    private var cursor = LineCursor()
    private var deferred = false
    public var offset: UInt64 { cursor.offset }
    /// Cumulative bytes read from rollout files by this reader, cold-start scans included; survives resets.
    public private(set) var bytesRead: UInt64 = 0
    public init() {}

    public mutating func update(from url: URL, expectedID: String? = nil, allowColdStart: Bool = true,
                                includingSubagents: Bool = true, onlySubagents: Bool = false) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let current = try FileStamp(file)
        let end = try file.seekToEnd()
        func shouldRead(_ meta: ThreadMetadata) -> Bool {
            meta.isIncluded && (meta.isSubagent ? includingSubagents : !onlySubagents)
        }
        if stamp != current || end < offset || state == nil || (deferred && state.map { shouldRead($0.meta) } == true) {
            guard allowColdStart else { return }
            let total = bytesRead
            self = RolloutReader()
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
            stamp = current
        }
        guard let meta = state?.meta, expectedID == nil || expectedID == meta.id else { return }
        guard shouldRead(meta) else { deferred = true; return }
        let decoder = JSONDecoder()
        let before = cursor.bytesRead
        defer { bytesRead += cursor.bytesRead - before }
        try cursor.read(file, through: end) { data in
            if let record = try? decoder.decode(RolloutRecord.self, from: data) {
                state?.consume(record, modifiedAt: current.modifiedAt)
            }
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
        let end = try file.seekToEnd()
        if stamp != current || end < cursor.offset {
            let total = bytesRead
            self = ThreadNames()
            stamp = current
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
    }
}
