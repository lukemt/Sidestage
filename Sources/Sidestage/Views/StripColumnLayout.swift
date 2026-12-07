import SwiftUI

/// Marks a strip row as a small item (rule 9a): neighbouring small rows share one line.
struct SmallCell: LayoutValueKey {
    static let defaultValue = false
}

/// Marks the first row of a group: a small one never shares a line with the row before it.
struct SmallRunStart: LayoutValueKey {
    static let defaultValue = false
}

/// The strip column: like a `VStack` with centred children, except that consecutive children
/// marked `SmallCell` are packed two per line, side by side around the centre (an odd last one
/// takes the left place). Every child keeps its own identity, so an item that turns small or
/// back slides to its new place instead of being replaced.
///
/// Not `vertical` (a strip at the top or bottom edge) it is the same turned by a quarter: a
/// row, its lines side by side, the two of a pair one above the other (the first on top).
struct StripColumnLayout: Layout {
    var spacing: CGFloat
    var vertical = true

    /// Extent of `size` along the strip, and across it.
    private func along(_ size: CGSize) -> CGFloat { vertical ? size.height : size.width }
    private func across(_ size: CGSize) -> CGFloat { vertical ? size.width : size.height }
    private func point(along: CGFloat, across: CGFloat) -> CGPoint {
        vertical ? CGPoint(x: across, y: along) : CGPoint(x: along, y: across)
    }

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

    /// Extent of a line along the strip.
    private func length(of line: Line, _ subviews: Subviews) -> CGFloat {
        switch line {
        case .single(let i):
            along(size(subviews[i]))
        case .pair(let a, let b):
            max(along(size(subviews[a])), b.map { along(size(subviews[$0])) } ?? 0)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = lines(subviews)
        guard !all.isEmpty else { return .zero }
        let widest: CGFloat = subviews.map { across(size($0)) }.max() ?? 0
        let thickness: CGFloat = (vertical ? proposal.width : proposal.height) ?? widest
        var length: CGFloat = spacing * CGFloat(all.count - 1)
        for line in all { length += self.length(of: line, subviews) }
        return vertical ? CGSize(width: thickness, height: length) : CGSize(width: length, height: thickness)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var start = vertical ? bounds.minY : bounds.minX
        let middle = vertical ? bounds.midX : bounds.midY
        for line in lines(subviews) {
            let lineLength = length(of: line, subviews)
            let centre = start + lineLength / 2
            switch line {
            case .single(let i):
                subviews[i].place(
                    at: point(along: centre, across: middle), anchor: .center, proposal: .unspecified)
            case .pair(let a, let b):
                let first = across(size(subviews[a]))
                subviews[a].place(
                    at: point(along: centre, across: middle - first / 2), anchor: .center,
                    proposal: .unspecified)
                if let b {
                    let second = across(size(subviews[b]))
                    subviews[b].place(
                        at: point(along: centre, across: middle + second / 2), anchor: .center,
                        proposal: .unspecified)
                }
            }
            start += lineLength + spacing
        }
    }
}
