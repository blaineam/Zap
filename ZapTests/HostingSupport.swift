import XCTest
import SwiftUI
import UIKit

/// SwiftUI only vends its accessibility tree once the process looks like it is
/// being automated (what XCUITest flips on). Do the same so tests can read
/// labels and activate controls.
private let axAutomationEnabled: Bool = {
    typealias Fn = @convention(c) (Bool) -> Void
    guard let h = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
          let sym = dlsym(h, "_AXSSetAutomationEnabled") else { return false }
    unsafeBitCast(sym, to: Fn.self)(true)
    return true
}()

/// Hosts a SwiftUI view in a real window so it lays out, appears and exposes
/// its accessibility tree — the seam the view tests use to read state and
/// "tap" controls without touching production code.
@MainActor
final class HostedView<Content: View> {
    let window: UIWindow
    let controller: UIHostingController<Content>

    init(_ view: Content, size: CGSize = CGSize(width: 390, height: 844)) {
        _ = axAutomationEnabled
        controller = UIHostingController(rootView: view)
        window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        settle()
    }

    /// A wait predicate's closure can hold the last reference and be released off the main thread.
    deinit {
        let window = window
        if Thread.isMainThread { MainActor.assumeIsolated { window.isHidden = true } }
        else { DispatchQueue.main.async { window.isHidden = true } }
    }

    func settle() {
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
    }

    /// Every accessibility object reachable from the hosted view.
    var elements: [NSObject] { Self.collect(controller.view, depth: 0) }

    var labels: [String] { elements.compactMap { $0.accessibilityLabel } }

    func element(label: String) -> NSObject? { elements.first { $0.accessibilityLabel == label } }

    func element(identifier: String) -> NSObject? {
        elements.first { Self.identifier(of: $0) == identifier }
    }

    private static func identifier(of e: NSObject) -> String? {
        let sel = NSSelectorFromString("accessibilityIdentifier")
        guard e.responds(to: sel) else { return nil }
        return e.value(forKey: "accessibilityIdentifier") as? String
    }

    func hasLabel(_ label: String) -> Bool { element(label: label) != nil }
    func hasLabel(containing text: String) -> Bool { labels.contains { $0.contains(text) } }

    /// Activates the control (the accessibility equivalent of a tap).
    @discardableResult func tap(label: String) -> Bool {
        guard let e = element(label: label) else { return false }
        return e.accessibilityActivate()
    }
    @discardableResult func tap(identifier: String) -> Bool {
        guard let e = element(identifier: identifier) else { return false }
        return e.accessibilityActivate()
    }

    private static func collect(_ root: NSObject, depth: Int) -> [NSObject] {
        guard depth < 14 else { return [] }
        var kids: [NSObject] = []
        if let els = root.accessibilityElements as? [NSObject] { kids += els }
        let n = root.accessibilityElementCount()
        if n != NSNotFound, n > 0 {
            kids += (0..<n).compactMap { root.accessibilityElement(at: $0) as? NSObject }
        }
        if let v = root as? UIView { kids += v.subviews }
        var out: [NSObject] = []
        for k in kids { out.append(k); out += collect(k, depth: depth + 1) }
        var seen = Set<ObjectIdentifier>()
        return out.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }
}

extension XCTestCase {
    /// Spins the run loop until `condition` holds (event-driven polling, no
    /// fixed sleeps) or fails the test after `timeout`.
    @MainActor
    func waitUntil(_ message: String = "condition", timeout: TimeInterval = 10,
                   file: StaticString = #filePath, line: UInt = #line,
                   _ condition: @escaping () -> Bool) {
        let exp = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        if XCTWaiter().wait(for: [exp], timeout: timeout) != .completed {
            XCTFail("Timed out waiting for \(message)", file: file, line: line)
        }
    }
}
