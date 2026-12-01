import AppKit

/// NSMenuItem that runs a closure. The player's right-click menu is built once per click as a plain NSMenu,
/// so nothing rebuilds it while it is open (a SwiftUI contextMenu re-rendered on every position update and flickered).
final class BlockItem: NSMenuItem {
    private let block: () -> Void
    init(_ title: String, checked: Bool = false, _ block: @escaping () -> Void) {
        self.block = block
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { block() }
}

extension NSMenu {
    func add(_ title: String, checked: Bool = false, _ block: @escaping () -> Void) { addItem(BlockItem(title, checked: checked, block)) }
    func sub(_ title: String, _ build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let m = NSMenu(title: title)
        build(m)
        item.submenu = m
        addItem(item)
    }
}
