import AppKit
import QuickLookUI

/// Drives the system Quick Look panel. Sits in the window's responder chain, where the panel looks
/// for its controller.
@MainActor
final class QuickLookController: NSResponder {
    weak var library: Library?
    weak var stage: StageNSView?
    private var isControlling = false

    func install(in window: NSWindow) {
        guard window.nextResponder !== self else { return }
        nextResponder = window.nextResponder
        window.nextResponder = self
    }

    func toggle() {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        } else if library?.focusedItem != nil {
            QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
        }
    }

    /// Shows the current selection if the panel is open.
    func refresh() {
        guard isControlling, let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        if library?.focusedItem == nil { panel.orderOut(nil) } else { panel.reloadData() }
    }

    override nonisolated func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override nonisolated func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            isControlling = true
            QLPreviewPanel.shared().dataSource = self
            QLPreviewPanel.shared().delegate = self
        }
    }

    override nonisolated func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            isControlling = false
            QLPreviewPanel.shared().dataSource = nil
            QLPreviewPanel.shared().delegate = nil
        }
    }
}

extension QuickLookController: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { library?.focusedItem == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        library?.focusedItem?.url as NSURL?
    }

    /// The panel is key while open; arrows keep browsing the carousel.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, let engine = library?.engine else { return false }
        switch event.keyCode {
        case Key.left, Key.up: engine.move(by: -1)
        case Key.right, Key.down: engine.move(by: 1)
        case Key.enter, Key.keypadEnter: library?.openFocused()
        default: return false
        }
        return true
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        stage?.focusedCoverScreenFrame ?? .zero
    }
}
