// Rule 29: the sizes of the board, and how its columns share the width.

import CoreGraphics
import SidestageCore

enum BoardLayout {
    /// Least distance of the card from the edges of the usable screen.
    static let margin: CGFloat = 48
    static let cardPadding: CGFloat = 16
    static let cornerRadius: CGFloat = 22
    /// The box a window's image is fitted into. It never shrinks: what does not fit scrolls.
    static let thumbnail = CGSize(width: 160, height: 100)
    static let tilePadding: CGFloat = 6
    static let titleHeight: CGFloat = 16
    static let titleGap: CGFloat = 4
    /// A window tile: the image, its title and the padding around both.
    static let tile = CGSize(
        width: thumbnail.width + 2 * tilePadding,
        height: thumbnail.height + titleGap + titleHeight + 2 * tilePadding)
    static let headerHeight: CGFloat = 28
    /// A line with its caption: "Not in the strip", "Not open".
    static let lineHeight: CGFloat = 26
    static let appIcon: CGFloat = 36
    static let appCell = CGSize(width: 46, height: 50)
    /// The third area shows this many rows and scrolls for the rest.
    static let maxAppRows = 3
    static let minContentWidth: CGFloat = 520
    static let permissionHeight: CGFloat = 34
    /// Edge length of the app icon on a window tile, and of the one shown in place of an image.
    static let badgeIcon: CGFloat = 24
    static let placeholderIcon: CGFloat = 48
}

/// The board's measures for one content: every size the view needs, so nothing is left to
/// greedy scroll views and the card is exactly as large as its content.
struct BoardMetrics: Equatable {
    /// Tiles side by side in each column.
    var tilesPerRow: [Int]
    /// Rows of the band above the line and of the band below it, the same in every column so
    /// the line runs straight through.
    var shownRows: Int
    var hiddenRows: Int
    /// The windows area as laid out, and the part of it on screen (it scrolls when smaller).
    var windowsSize: CGSize
    var windowsViewport: CGSize
    var appsPerRow: Int
    var appsViewportHeight: CGFloat
    /// Width of the card's content.
    var contentWidth: CGFloat

    func columnWidth(_ index: Int) -> CGFloat {
        CGFloat(tilesPerRow[index]) * BoardLayout.tile.width
    }

    /// `columns` are the window counts above and below the line per Space, `available` the
    /// usable screen.
    ///
    /// Every column starts one tile wide. While there is width left, the column with the most
    /// rows gets one more tile per row, until every band is a single row or the width is used
    /// up. So the card grows wide before it grows tall.
    static func compute(
        columns: [(shown: Int, hidden: Int)], apps: Int, available: CGSize, showsPermission: Bool
    ) -> BoardMetrics {
        let chrome = 2 * (BoardLayout.margin + BoardLayout.cardPadding)
        let width = max(available.width - chrome, BoardLayout.tile.width)
        func rows(_ count: Int, _ perRow: Int) -> Int { (count + perRow - 1) / perRow }

        var perRow = [Int](repeating: 1, count: columns.count)
        var used = CGFloat(columns.count) * BoardLayout.tile.width
        while used + BoardLayout.tile.width <= width {
            let growable = columns.indices.filter { perRow[$0] < max(columns[$0].shown, columns[$0].hidden) }
            func height(_ index: Int) -> Int {
                rows(columns[index].shown, perRow[index]) + rows(columns[index].hidden, perRow[index])
            }
            guard let tallest = growable.max(by: { (height($0), -$0) < (height($1), -$1) }) else { break }
            perRow[tallest] += 1
            used += BoardLayout.tile.width
        }
        let shownRows = columns.indices.map { rows(columns[$0].shown, perRow[$0]) }.max() ?? 0
        let hiddenRows = columns.indices.map { rows(columns[$0].hidden, perRow[$0]) }.max() ?? 0
        let windowsSize = CGSize(
            width: used,
            height: BoardLayout.headerHeight + CGFloat(shownRows) * BoardLayout.tile.height
                + (hiddenRows > 0 ? BoardLayout.lineHeight + CGFloat(hiddenRows) * BoardLayout.tile.height : 0))
        let contentWidth = min(width, max(used, BoardLayout.minContentWidth))

        let appsPerRow = max(1, Int(contentWidth / BoardLayout.appCell.width))
        let appRows = min(rows(apps, appsPerRow), BoardLayout.maxAppRows)
        let appsViewportHeight = CGFloat(appRows) * BoardLayout.appCell.height
        let below = (apps > 0 ? BoardLayout.lineHeight + appsViewportHeight : 0)
            + (showsPermission ? BoardLayout.permissionHeight : 0)
        let height = max(available.height - chrome - below, BoardLayout.headerHeight + BoardLayout.tile.height)
        return BoardMetrics(
            tilesPerRow: perRow, shownRows: shownRows, hiddenRows: hiddenRows,
            windowsSize: windowsSize,
            windowsViewport: CGSize(width: min(used, contentWidth), height: min(windowsSize.height, height)),
            appsPerRow: appsPerRow, appsViewportHeight: appsViewportHeight, contentWidth: contentWidth)
    }
}
