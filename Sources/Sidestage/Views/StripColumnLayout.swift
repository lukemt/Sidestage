import SwiftUI

/// Marks a strip row as a small item (rule 9a): neighbouring small rows share one line.
struct SmallCell: LayoutValueKey {
    static let defaultValue = false
}

/// Rule 10a: the section of a row or of a backdrop, a `StripSection` id.
struct SectionID: LayoutValueKey {
    static let defaultValue = ""
}

/// Rule 10a: marks a child as the background of its section instead of a row.
struct SectionBackdrop: LayoutValueKey {
    static let defaultValue = false
}

/// The strip column: its rows stand in sections (rule 10a), a new one wherever the `SectionID`
/// of the rows changes. A section is like a `VStack` with centred children, except that
/// consecutive children marked `SmallCell` are packed two per line, side by side around the
/// centre (an odd last one takes the left place; one that is alone in its section the middle).
/// Every child keeps its own identity, so an item that turns small or back, or changes
/// section, slides to its new place instead of being replaced.
///
/// A child marked `SectionBackdrop` is laid over the whole of its section: the rows with
/// `padding` before and after them, across the full thickness. Sections are `gap` apart.
///
/// Not `vertical` (a strip at the top or bottom edge) it is the same turned by a quarter: a
/// row, its lines side by side, the two of a pair one above the other (the first on top).
struct StripColumnLayout: Layout {
    var spacing: CGFloat
    var vertical = true
    var padding: CGFloat = StripLayout.contentPadding
    var gap: CGFloat = StripLayout.sectionGap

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

    private struct Section {
        var id: String
        var lines: [Line] = []
    }

    /// The rows in their sections, lines formed. Backdrops are no rows.
    private func sections(_ subviews: Subviews) -> [Section] {
        var result: [Section] = []
        var rows: [Int] = []
        func close() {
            guard let first = rows.first else { return }
            var section = Section(id: subviews[first][SectionID.self])
            var index = 0
            while index < rows.count {
                if subviews[rows[index]][SmallCell.self] {
                    let next = index + 1 < rows.count && subviews[rows[index + 1]][SmallCell.self]
                        ? rows[index + 1] : nil
                    section.lines.append(.pair(rows[index], next))
                    index += next == nil ? 1 : 2
                } else {
                    section.lines.append(.single(rows[index]))
                    index += 1
                }
            }
            result.append(section)
            rows = []
        }
        for index in subviews.indices where !subviews[index][SectionBackdrop.self] {
            if let last = rows.last, subviews[last][SectionID.self] != subviews[index][SectionID.self] {
                close()
            }
            rows.append(index)
        }
        close()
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

    /// Extent of a section along the strip, its padding included.
    private func length(of section: Section, _ subviews: Subviews) -> CGFloat {
        var length = 2 * padding + spacing * CGFloat(section.lines.count - 1)
        for line in section.lines { length += self.length(of: line, subviews) }
        return length
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = sections(subviews)
        guard !all.isEmpty else { return .zero }
        let widest: CGFloat = subviews.filter { !$0[SectionBackdrop.self] }.map { across(size($0)) }.max() ?? 0
        let thickness: CGFloat = (vertical ? proposal.width : proposal.height) ?? widest
        var length: CGFloat = gap * CGFloat(all.count - 1)
        for section in all { length += self.length(of: section, subviews) }
        return vertical ? CGSize(width: thickness, height: length) : CGSize(width: length, height: thickness)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var start = vertical ? bounds.minY : bounds.minX
        let middle = vertical ? bounds.midX : bounds.midY
        let thickness = across(bounds.size)
        for section in sections(subviews) {
            let sectionLength = length(of: section, subviews)
            for index in subviews.indices
            where subviews[index][SectionBackdrop.self] && subviews[index][SectionID.self] == section.id {
                subviews[index].place(
                    at: point(along: start, across: middle - thickness / 2), anchor: .topLeading,
                    proposal: ProposedViewSize(
                        vertical
                            ? CGSize(width: thickness, height: sectionLength)
                            : CGSize(width: sectionLength, height: thickness)))
            }
            var lineStart = start + padding
            for line in section.lines {
                let lineLength = length(of: line, subviews)
                let centre = lineStart + lineLength / 2
                switch line {
                case .single(let i):
                    subviews[i].place(
                        at: point(along: centre, across: middle), anchor: .center, proposal: .unspecified)
                case .pair(let a, let b):
                    // Alone in its section a small item stands in the middle.
                    let first = section.lines.count == 1 && b == nil ? 0 : across(size(subviews[a]))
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
                lineStart += lineLength + spacing
            }
            start += sectionLength + gap
        }
    }
}
