// Rule 29: the board's card. One column per Space, a line between the windows whose item is in
// the strip and those whose item is hidden, and below a second line the apps without a window.

import AppKit
import SidestageCore
import SwiftUI

struct BoardView: View {
    let state: BoardViewState
    let icons: IconProviding

    private var metrics: BoardMetrics {
        BoardMetrics.compute(
            columns: state.board.columns.map { ($0.shown.count, $0.hidden.count) },
            apps: state.apps.count, available: state.available, showsPermission: state.needsPermission)
    }

    var body: some View {
        ZStack {
            // The rest of the screen, dimmed. A click there closes the board.
            Color.black.opacity(state.isVisible ? 0.28 : 0)
                .contentShape(Rectangle())
                .onTapGesture { state.handler?.close() }
                .accessibilityHidden(true)
            card
                .scaleEffect(state.isVisible ? 1 : 0.96)
                .opacity(state.isVisible ? 1 : 0)
                .padding(state.insets)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand { state.handler?.close() }
    }

    private var card: some View {
        let metrics = metrics
        return VStack(alignment: .leading, spacing: 0) {
            if state.needsPermission {
                BoardPermissionNotice { state.handler?.requestPermission() }
                    .frame(height: BoardLayout.permissionHeight, alignment: .top)
            }
            windows(metrics)
            if !state.apps.isEmpty {
                BoardLine(caption: "Not open")
                apps(metrics)
            }
        }
        .frame(width: metrics.contentWidth, alignment: .leading)
        .padding(BoardLayout.cardPadding)
        // The glass is drawn on a clear colour, which takes no clicks: without a hit layer a
        // click between the tiles would reach the dimmed screen and close the board.
        .background(
            RoundedRectangle(cornerRadius: BoardLayout.cornerRadius)
                .fill(Color.black.opacity(0.001))
                .onTapGesture {})
        .glassEffect(.regular, in: .rect(cornerRadius: BoardLayout.cornerRadius))
    }

    // MARK: Windows

    @ViewBuilder private func windows(_ metrics: BoardMetrics) -> some View {
        if metrics.windowsViewport == metrics.windowsSize {
            windowsContent(metrics)
        } else {
            ScrollView([.horizontal, .vertical]) { windowsContent(metrics) }
                .frame(width: metrics.windowsViewport.width, height: metrics.windowsViewport.height)
        }
    }

    private func windowsContent(_ metrics: BoardMetrics) -> some View {
        let columns = Array(state.board.columns.enumerated())
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(columns, id: \.element.id) { index, column in
                    BoardColumnHeader(column: column)
                        .frame(width: metrics.columnWidth(index), height: BoardLayout.headerHeight, alignment: .leading)
                }
            }
            band(\.shown, rows: metrics.shownRows, metrics)
            if metrics.hiddenRows > 0 {
                BoardLine(caption: "Not in the strip")
                band(\.hidden, rows: metrics.hiddenRows, metrics)
            }
        }
        .frame(width: metrics.windowsSize.width, height: metrics.windowsSize.height, alignment: .topLeading)
        // The column of the Space being shown is tinted, from its header down through both bands.
        .background(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(columns, id: \.element.id) { index, column in
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(column.isCurrent ? 0.07 : 0))
                        .frame(width: metrics.columnWidth(index))
                }
            }
        }
    }

    /// One band: every column's windows of it, as many side by side as the column is wide.
    private func band(
        _ windows: KeyPath<Board.Column, [WindowInfo]>, rows: Int, _ metrics: BoardMetrics
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(state.board.columns.enumerated()), id: \.element.id) { index, column in
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(BoardLayout.tile.width), spacing: 0),
                        count: metrics.tilesPerRow[index]),
                    alignment: .leading, spacing: 0
                ) {
                    ForEach(column[keyPath: windows]) { window in
                        BoardTileView(
                            window: window, title: state.title(of: window),
                            image: state.thumbnails.images[window.id],
                            badge: icons.icon(for: window.appID, size: BoardLayout.badgeIcon),
                            placeholder: icons.icon(for: window.appID, size: BoardLayout.placeholderIcon)
                        ) {
                            state.handler?.activate(window)
                        }
                    }
                }
                .frame(
                    width: metrics.columnWidth(index), height: CGFloat(rows) * BoardLayout.tile.height,
                    alignment: .topLeading)
            }
        }
    }

    // MARK: Apps

    private func apps(_ metrics: BoardMetrics) -> some View {
        ScrollView(.vertical) {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.fixed(BoardLayout.appCell.width), spacing: 0), count: metrics.appsPerRow),
                alignment: .leading, spacing: 0
            ) {
                ForEach(state.apps) { app in
                    BoardAppView(app: app, icon: icons.icon(for: app.id, size: BoardLayout.appIcon)) {
                        state.handler?.open(app: app.id)
                    }
                }
            }
        }
        .frame(height: metrics.appsViewportHeight)
    }
}

/// "Desktop 2", or the app of a full-screen Space with the full-screen glyph.
struct BoardColumnHeader: View {
    let column: Board.Column

    private var title: String {
        if column.kind == .fullscreen {
            return (column.shown + column.hidden).first?.appName ?? "Full Screen"
        }
        return column.desktopNumber.map { "Desktop \($0)" } ?? "Desktop"
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .lineLimit(1)
            if column.kind == .fullscreen {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .accessibilityLabel("full screen")
            }
        }
        .font(.system(size: 12, weight: column.isCurrent ? .bold : .semibold))
        .foregroundStyle(column.isCurrent ? .primary : .secondary)
        .padding(.horizontal, BoardLayout.tilePadding + 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A thin line with its caption in front: what stands below it.
struct BoardLine: View {
    let caption: String

    var body: some View {
        HStack(spacing: 8) {
            Text(caption.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .fixedSize()
            Rectangle()
                .fill(Color.primary.opacity(0.18))
                .frame(height: 1)
        }
        .padding(.horizontal, BoardLayout.tilePadding + 2)
        .frame(height: BoardLayout.lineHeight)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One window: its image (the app icon while there is none), the app icon as a mark at the
/// lower corner and one line of title.
struct BoardTileView: View {
    let window: WindowInfo
    let title: String
    let image: CGImage?
    let badge: NSImage
    let placeholder: NSImage
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: BoardLayout.titleGap) {
            picture
                .frame(width: BoardLayout.thumbnail.width, height: BoardLayout.thumbnail.height)
            Text(title)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary.opacity(0.85))
                .frame(width: BoardLayout.thumbnail.width, height: BoardLayout.titleHeight)
        }
        .padding(BoardLayout.tilePadding)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.14 : 0)))
        .opacity(window.isMinimized ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(window.isMinimized ? "\(title) (minimized)" : title)
        .accessibilityElement()
        .accessibilityLabel(title == window.appName ? title : "\(window.appName), \(title)")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var picture: some View {
        if let image {
            let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                // The app's mark sits on the image's own corner, whatever its shape.
                .overlay(alignment: .bottomLeading) {
                    Image(nsImage: badge)
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                        .offset(x: -5, y: 5)
                }
                .transition(.opacity)
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .overlay(Image(nsImage: placeholder))
        }
    }
}

/// An app of the third area: its icon, with a dot when it runs.
struct BoardAppView: View {
    let app: BoardApp
    let icon: NSImage
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: icon)
            Circle()
                .fill(Color.primary.opacity(app.isRunning ? 0.6 : 0))
                .frame(width: 4, height: 4)
        }
        .frame(width: BoardLayout.appCell.width, height: BoardLayout.appCell.height)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.14 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .help(app.name)
        .accessibilityElement()
        .accessibilityLabel(app.isRunning ? "\(app.name), running" : app.name)
        .accessibilityAddTraits(.isButton)
    }
}

/// Shown while window images cannot be taken: what is missing and the way to allow it.
struct BoardPermissionNotice: View {
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .foregroundStyle(.secondary)
            Text("Window previews need the Screen Recording permission.")
                .foregroundStyle(.secondary)
            Button("Allow…", action: action)
                .controlSize(.small)
        }
        .font(.system(size: 12))
        .padding(.horizontal, BoardLayout.tilePadding + 2)
    }
}
