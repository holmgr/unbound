import AppKit
import SwiftUI
import Testing

/// No screenshot, snapshot, recording or UI hierarchy export in this fixture.
@MainActor final class ShieldedHost {
    let window: NSWindow
    let view: NSView
    private enum Failure: Error { case timeout(Int) }

    init(dark: Bool, width: CGFloat = 480, height: CGFloat = 420, @ViewBuilder content: () -> some View) {
        #expect(HostedScene.isActive)
        _ = NSApplication.shared
        let host = NSHostingController(
            rootView: content()
                .environment(\.accessibilityEnabled, true)
                .frame(minWidth: 480, minHeight: 420))
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentViewController = host
        window.setContentSize(frame.size)
        view = host.view
    }

    var available: NSRect { window.convertToScreen(view.convert(view.bounds, to: nil)) }

    func elements(from root: NSView? = nil, windowRoot: Bool = false) -> [AnyObject] {
        var queue: [AnyObject] = windowRoot ? [window] : [root ?? view]
        var seen = Set<ObjectIdentifier>()
        var result: [AnyObject] = []
        while let node = queue.popLast(), seen.count < 1024 {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            result.append(node)
            // A native scroll view can host each SwiftUI list row in a separate
            // NSView. Offscreen AppKit does not always publish its AX children.
            if let view = node as? NSView, !view.isHiddenOrHasHiddenAncestor {
                queue.append(contentsOf: view.subviews)
            }
            let children: [Any]? = node.accessibilityChildren?()
            if let children { queue += children.map { $0 as AnyObject } }
            // AppKit sometimes returns SwiftUI accessibility objects that only
            // implement the Objective-C selectors of the declared protocol.
            if let navigation = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
                for element in navigation { queue.append(element as AnyObject) }
            }
        }
        return result
    }

    func element(_ identifier: String) -> AnyObject? {
        for node in elements() {
            if node.accessibilityIdentifier?() == identifier { return node }
        }
        return nil
    }

    func fits(_ identifier: String) -> Bool {
        guard let frame = element(identifier)?.accessibilityFrame?() else { return false }
        return !frame.isEmpty && available.contains(frame)
    }

    func press(_ identifier: String) -> Bool {
        guard let button = element(identifier), button.accessibilityRole?() == .button else { return false }
        return button.accessibilityPerformPress?() == true
    }

    func settle(at location: SourceLocation = #_sourceLocation, until ready: @MainActor () -> Bool)
        async throws
    {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(16))
        } while ContinuousClock.now < deadline
        Issue.record("The private scene did not reach the expected state.", sourceLocation: location)
        throw Failure.timeout(location.line)
    }
}
