import Foundation

/// The single place that words a duration. `minutes` is already rounded down by the caller.
public func durationText(minutes: Int) -> String {
    if minutes < 60 { return "\(minutes) 分钟" }
    let hours = minutes / 60, rest = minutes % 60
    return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
}

extension String {
    var taskTitle: String {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = text.prefix { !$0.isNewline }
        let title = firstLine.drop { $0.isWhitespace || "#>-*".contains($0) }
        return title.trimmingCharacters(in: .whitespaces).shortened(to: 40)
    }

    package var singleLineActivity: String {
        // Remove matching Markdown delimiters and keep an unpaired backtick literal.
        let plain = contains("`") ? replacingOccurrences(
            of: #"(?<!`)(`+)(?!`)([\s\S]*?)(?<!`)\1(?!`)"#, with: "$2",
            options: .regularExpression, range: nil) : self
        return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var commentarySentence: String? {
        let lines = split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let text = lines.filter { !$0.isEmpty && !$0.hasPrefix("::") }.joined(separator: " ").singleLineActivity
        guard !text.isEmpty else { return nil }
        for index in text.indices {
            let ch = text[index]
            let next = text.index(after: index)
            if "。！？；".contains(ch) || (".!?".contains(ch) && next < text.endIndex && text[next] == " ") {
                return String(text[...index]).shortened(to: 60)
            }
        }
        return text.shortened(to: 60)
    }

    package func shortened(to limit: Int) -> String {
        let visible = prefix(limit)
        return visible.endIndex == endIndex ? self : visible + "…"
    }
}
