import Foundation

/// Empty manual and annotated selections must never silently expand to the whole book.
enum OwlExportScope: String, CaseIterable {
    case current = "当前页", all = "全部", selected = "选页", annotated = "有批注"

    func indices(count: Int, current: Int?, picked: [Int], annotated: [Int]) -> [Int] {
        let valid = 0..<max(count, 0)
        switch self {
        case .current: return current.map { valid.contains($0) ? [$0] : [] } ?? []
        case .all: return Array(valid)
        case .selected, .annotated:
            var seen = Set<Int>()
            return (self == .selected ? picked : annotated).filter { valid.contains($0) && seen.insert($0).inserted }
        }
    }
}

/// Switching to a one-page movie is temporary. Keep both range and tap order.
struct OwlExportSelectionSnapshot {
    let scope: OwlExportScope
    let range: ClosedRange<Int>
    let order: OwlExportPageOrder
}

enum OwlExportTarget: String, CaseIterable {
    case share = "系统分享", files = "存到文件", print = "打印"
}

enum OwlExportNaming {
    static func title(_ name: String, fallback: String) -> String {
        let cleaned = name.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).isEmpty ? fallback : cleaned
    }
}


/// Centre the whole content on the source sheet. Equal margins on both axes
/// make the same mapping valid for UIKit (top left) and PDF (bottom left).
struct OwlPDFPlacement: Sendable {
    let size: CGSize
    let scale: CGFloat
    let offset: CGPoint

    init(content: CGSize, fitTo paper: CGSize?) {
        if let paper, content.width > 0, content.height > 0, paper.width > 0, paper.height > 0 {
            size = paper
            let factor = min(paper.width / content.width, paper.height / content.height)
            scale = factor
            offset = CGPoint(x: (paper.width - content.width * factor) / 2,
                             y: (paper.height - content.height * factor) / 2)
        } else {
            size = content
            scale = 1
            offset = .zero
        }
    }

    func map(_ box: CGRect) -> CGRect {
        CGRect(x: offset.x + box.minX * scale, y: offset.y + box.minY * scale,
               width: box.width * scale, height: box.height * scale)
    }
}
