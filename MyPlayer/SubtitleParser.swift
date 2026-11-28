import Foundation

enum SubtitleParser {

    /// 根据扩展名自动选择解析器
    static func parse(text: String, ext: String) -> [SubtitleCue] {
        switch ext.lowercased() {
        case "srt": return parseSRT(text)
        case "vtt": return parseVTT(text)
        case "ass", "ssa": return parseASS(text)
        default: return parseSRT(text)
        }
    }

    // MARK: - SRT

    static func parseSRT(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let blocks = normalized.components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard lines.count >= 2 else { continue }

            // 找到时间行（可能第一行是序号）
            guard let idx = lines.firstIndex(where: { $0.contains("-->") }),
                  lines.count > idx + 1 else { continue }

            let timeLine = lines[idx]
            let parts = timeLine.components(separatedBy: "-->")
            guard parts.count == 2 else { continue }
            guard let start = parseTime(parts[0].trimmingCharacters(in: .whitespaces)),
                  let end = parseTime(parts[1].trimmingCharacters(in: .whitespaces)) else { continue }

            let contentLines = lines[(idx + 1)...]
            let content = contentLines.joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if content.isEmpty { continue }
            cues.append(SubtitleCue(start: start, end: end, text: content))
        }
        return cues
    }

    // MARK: - VTT

    static func parseVTT(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            guard let ti = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[ti].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseTime(parts[0].trimmingCharacters(in: .whitespaces)),
                  let end = parseTime(parts[1].trimmingCharacters(in: .whitespaces)) else { continue }
            let content = lines[(ti + 1)...].joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if content.isEmpty { continue }
            cues.append(SubtitleCue(start: start, end: end, text: content))
        }
        return cues
    }

    // MARK: - ASS / SSA（只取文本，忽略定位与特效）

    static func parseASS(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        var inEvents = false

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inEvents = line.lowercased().contains("events")
                continue
            }
            guard inEvents, line.lowercased().hasPrefix("dialogue:") else { continue }

            let body = line.replacingOccurrences(of: "Dialogue:", with: "", options: .caseInsensitive)
            let fields = body.components(separatedBy: ",")
            guard fields.count >= 10 else { continue }

            let start = fields[1].trimmingCharacters(in: .whitespaces)
            let end = fields[2].trimmingCharacters(in: .whitespaces)
            guard let s = parseTime(start), let e = parseTime(end) else { continue }

            let text = fields[9...].joined(separator: ",")
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "{[^}]*}", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\[a-zA-Z]+", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)

            if text.isEmpty { continue }
            cues.append(SubtitleCue(start: s, end: e, text: text))
        }
        return cues
    }

    // MARK: - 时间解析

    /// 支持 00:01:23,456 / 00:01:23.456 / 0:01:23 / 01:23
    static func parseTime(_ raw: String) -> Double? {
        let cleaned = raw.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        let comps = cleaned.components(separatedBy: ":")
        var seconds: Double = 0

        switch comps.count {
        case 3:
            guard let h = Double(comps[0]), let m = Double(comps[1]), let s = Double(comps[2]) else { return nil }
            seconds = h * 3600 + m * 60 + s
        case 2:
            guard let m = Double(comps[0]), let s = Double(comps[1]) else { return nil }
            seconds = m * 60 + s
        case 1:
            guard let s = Double(comps[0]) else { return nil }
            seconds = s
        default:
            return nil
        }
        return seconds
    }

    /// 根据当前时间取字幕文本，带延迟偏移
    static func text(at time: Double, cues: [SubtitleCue], delay: Double) -> String {
        let t = time - delay
        return cues.filter { t >= $0.start && t <= $0.end }
            .map(\.text)
            .joined(separator: "\n")
    }
}
