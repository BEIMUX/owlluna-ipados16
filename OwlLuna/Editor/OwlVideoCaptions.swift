import Foundation

/// F07 本地字幕: an imported SRT/VTT track, parsed once and looked up
/// half-open [start, end) exactly like the Bilibili caption timeline,
/// so the boundary frame at 10.000 s shows the cue that starts there.
struct OwlLocalCaptionCue: Equatable, Sendable {
    let from: Double
    let to: Double
    let content: String
}

struct OwlLocalCaptionTimeline: Sendable {
    private let cues: [OwlLocalCaptionCue]
    private let maxEnd: [Double]
    let name: String

    var count: Int { cues.count }
    var isEmpty: Bool { cues.isEmpty }

    init(cues: [OwlLocalCaptionCue], name: String) {
        self.name = name
        self.cues = cues.prefix(40_000).compactMap { cue in
            let cleaned = OwlBilibiliCaptionTimeline.clean(
                Self.stripMarkup(cue.content))
            guard cue.from >= 0, cue.from.isFinite, cue.to.isFinite,
                  cue.to > cue.from, !cleaned.isEmpty else { return nil }
            return OwlLocalCaptionCue(from: cue.from, to: cue.to, content: cleaned)
        }.enumerated().sorted {
            $0.element.from == $1.element.from
                ? $0.offset < $1.offset : $0.element.from < $1.element.from
        }.map(\.element)
        var latest: Double = 0
        self.maxEnd = self.cues.map { cue in
            latest = max(latest, cue.to)
            return latest
        }
    }

    /// Half-open [from, to): at the exact switch instant the new cue
    /// wins and the old one is gone (F07 boundary frame).
    func text(at time: Double) -> String? {
        guard time.isFinite, time >= 0 else { return nil }
        var lo = 0
        var hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].from <= time { lo = mid + 1 } else { hi = mid }
        }
        var texts: [String] = []
        while lo > 0, maxEnd[lo - 1] > time, texts.count < 8 {
            lo -= 1
            let cue = cues[lo]
            if cue.to > time && !texts.contains(cue.content) {
                texts.append(cue.content)
            }
        }
        let text = OwlBilibiliCaptionTimeline.clean(
            texts.reversed().joined(separator: "\n"))
        return text.isEmpty ? nil : text
    }

    /// VTT inline tags (<c>, <v Speaker>, timestamps) and SRT font
    /// tags never reach the page; the words do.
    static func stripMarkup(_ text: String) -> String {
        var result = ""
        var inTag = false
        for character in text {
            if character == "<" { inTag = true; continue }
            if character == ">" { inTag = false; continue }
            if !inTag { result.append(character) }
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}

enum OwlCaptionFile {
    static let extensions: Set<String> = ["srt", "vtt"]

    /// Parse SRT or VTT bytes. Returns nil when no usable cue is
    /// found, so a wrong file is refused instead of stored empty.
    static func parse(_ data: Data, name: String) -> OwlLocalCaptionTimeline? {
        guard data.count <= 8_000_000 else { return nil }
        let text = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        var cues: [OwlLocalCaptionCue] = []
        // Blocks are separated by blank lines in both formats.
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let timingIndex = lines.firstIndex(where: {
                $0.contains("-->")
            }) else { continue }
            let timing = lines[timingIndex]
            let parts = timing.components(separatedBy: "-->")
            guard parts.count == 2,
                  let from = timestamp(parts[0]),
                  let to = timestamp(parts[1]) else { continue }
            let body = lines[(timingIndex + 1)...]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            guard !body.isEmpty else { continue }
            cues.append(OwlLocalCaptionCue(from: from, to: to, content: body))
        }
        let timeline = OwlLocalCaptionTimeline(cues: cues, name: name)
        return timeline.isEmpty ? nil : timeline
    }

    /// "00:01:23,456" (SRT), "01:23.456" / "00:01:23.456" (VTT),
    /// cue settings after the end time are ignored.
    static func timestamp(_ raw: String) -> Double? {
        let field = raw.trimmingCharacters(in: .whitespaces)
            .split(separator: " ").first.map(String.init) ?? ""
        let normalized = field.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (index, part) in parts.enumerated() {
            if index == parts.count - 1 {
                guard let seconds = Double(part), seconds >= 0, seconds < 60
                else { return nil }
                total = total * 60 + seconds
            } else {
                guard let value = Double(part), value >= 0,
                      value == value.rounded() else { return nil }
                total = total * 60 + value
            }
        }
        return total.isFinite && total <= 315_360_000 ? total : nil
    }
}
