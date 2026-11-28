import SidestageCore

struct WindowTitleCache {
    private var titles: [WindowID: String] = [:]

    init() {}

    mutating func record(_ title: String?, for id: WindowID) {
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        titles[id] = title
    }

    mutating func prune(keeping live: Set<WindowID>) {
        titles = titles.filter { live.contains($0.key) }
    }

    func title(for id: WindowID) -> String? { titles[id] }

    var count: Int { titles.count }
}
