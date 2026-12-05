import SwiftUI

/// Marks a strip row as a small item (rule 9a): neighbouring small rows share one line.
struct SmallCell: LayoutValueKey {
    static let defaultValue = false
}

/// Marks a row that begins a new run of small items (a desktop group's recency tail): it never
/// shares a line with the row before it.
struct SmallRunStart: LayoutValueKey {
    static let defaultValue = false
}

/// The strip column: like a `VStack` with centred children, except that consecutive children
/// marked `SmallCell` are packed two per line, side by side around the centre (an odd last one
/// takes the left place). Every child keeps its own identity, so an item that turns small or
/// back slides to its new place instead of being replaced.
struct StripColumnLayout: Layout {
    var spacing: CGFloat

    private enum Line {
        case single(Int)
        case pair(Int, Int?)
    }

    private func lines(_ subviews: Subviews) -> [Line] {
        var result: [Line] = []
        var index = 0
        while index < subviews.count {
            if subviews[index][SmallCell.self] {
                let next = index + 1 < subviews.count && subviews[index + 1][SmallCell.self]
                    && !subviews[index + 1][SmallRunStart.self] ? index + 1 : nil
                result.append(.pair(index, next))
                index += next == nil ? 1 : 2
            } else {
                result.append(.single(index))
                index += 1
            }
        }
        return result
    }

    private func size(_ subview: LayoutSubview) -> CGSize {
        subview.sizeThatFits(.unspecified)
    }

    private func height(of line: Line, _ subviews: Subviews) -> CGFloat {
        switch line {
        case .single(let i):
            size(subviews[i]).height
        case .pair(let a, let b):
            max(size(subviews[a]).height, b.map { size(subviews[$0]).height } ?? 0)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = lines(subviews)
        guard !all.isEmpty else { return .zero }
        let widths: [CGFloat] = subviews.map { size($0).width }
        let width: CGFloat = proposal.width ?? widths.max() ?? 0
        var height: CGFloat = spacing * CGFloat(all.count - 1)
        for line in all { height += self.height(of: line, subviews) }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews) {
            let lineHeight = height(of: line, subviews)
            let midY = y + lineHeight / 2
            switch line {
            case .single(let i):
                subviews[i].place(
                    at: CGPoint(x: bounds.midX, y: midY), anchor: .center, proposal: .unspecified)
            case .pair(let a, let b):
                let left = size(subviews[a]).width
                subviews[a].place(
                    at: CGPoint(x: bounds.midX - left / 2, y: midY), anchor: .center,
                    proposal: .unspecified)
                if let b {
                    let right = size(subviews[b]).width
                    subviews[b].place(
                        at: CGPoint(x: bounds.midX + right / 2, y: midY), anchor: .center,
                        proposal: .unspecified)
                }
            }
            y += lineHeight + spacing
        }
    }
}
