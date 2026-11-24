import Darwin
import Foundation

struct RolloutCatalog {
    private struct Day {
        let modified: timespec
        let files: [URL]
    }
    private var firstDay: Date?
    private var directories = [URL]()
    private var days: [URL: Day] = [:]
    private var matches: [String: [URL]] = [:]

    mutating func refresh(root: URL, now: Date, ids: Set<String>) throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        if firstDay != today {
            firstDay = today
            directories = (0..<14).compactMap { offset in
                guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
                let d = calendar.dateComponents([.year, .month, .day], from: date)
                return root.appendingPathComponent(String(format: "%04d/%02d/%02d", d.year!, d.month!, d.day!))
            }
        }
        var current = [URL: Day]()
        var changed = false
        for url in directories {
            var info = stat()
            guard stat(url.path, &info) == 0 else {
                if errno == ENOENT { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let modified = info.st_mtimespec
            if let day = days[url], day.modified.tv_sec == modified.tv_sec && day.modified.tv_nsec == modified.tv_nsec {
                current[url] = day
                continue
            }
            let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
            let files = names.filter { $0.hasPrefix("rollout-") && $0.hasSuffix(".jsonl") }
            current[url] = Day(modified: modified, files: files.map { url.appendingPathComponent($0) })
            changed = true
        }
        if changed || days.keys != current.keys { matches.removeAll() }
        days = current
        matches = matches.filter { ids.contains($0.key) }
        for id in ids where matches[id] == nil {
            matches[id] = days.values.flatMap { $0.files.filter { $0.lastPathComponent.contains(id) } }
        }
    }

    func candidates(for id: String) -> [URL] {
        Self.newestFirst(matches[id] ?? [])
    }

    static func newestFirst(_ urls: [URL]) -> [URL] {
        guard urls.count > 1 else { return urls }
        return urls.map { url in
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            return (url, attrs?[.modificationDate] as? Date ?? .distantPast)
        }.sorted { ($0.1, $0.0.path) > ($1.1, $1.0.path) }.map(\.0)
    }
}
