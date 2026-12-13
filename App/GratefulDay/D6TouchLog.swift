#if DEBUG
import UIKit
import ObjectiveC

/// D6 probe. NEVER MERGE. With `-d6TouchLog`, writes every touch the app
/// receives to stdout, which the test result bundle keeps. For an ignored
/// tap the log separates:
/// - no "app" line: the touch never reached the app;
/// - "app" and "window" lines but no "set": the touch arrived and was dropped;
/// - a "set" line: the choice changed and the screen didn't show it.
@MainActor
enum D6TouchLog {
    static let on = ProcessInfo.processInfo.arguments.contains("-d6TouchLog")

    static func line(_ text: @autoclosure () -> String) {
        guard on else { return }
        print("D6 \(String(format: "%.3f", Date.now.timeIntervalSince1970)) \(text())")
        fflush(stdout)
    }

    static func install() {
        guard on else { return }
        exchange(UIApplication.self, #selector(UIApplication.sendEvent(_:)), #selector(UIApplication.d6_sendEvent(_:)))
        exchange(UIWindow.self, #selector(UIWindow.sendEvent(_:)), #selector(UIWindow.d6_sendEvent(_:)))
        line("installed")
    }

    private static func exchange(_ type: AnyClass, _ a: Selector, _ b: Selector) {
        guard let x = class_getInstanceMethod(type, a), let y = class_getInstanceMethod(type, b) else {
            line("install FAILED \(a)")
            return
        }
        method_exchangeImplementations(x, y)
    }

    static func describe(_ touch: UITouch) -> String {
        let p = touch.location(in: nil)
        let age = ProcessInfo.processInfo.systemUptime - touch.timestamp
        return "phase=\(touch.phase.rawValue) at=(\(Int(p.x)),\(Int(p.y))) age=\(String(format: "%.3f", age))"
            + " view=\(touch.view.map { String(describing: type(of: $0)) } ?? "nil")"
    }

    static func recognizers(_ touch: UITouch) -> String {
        (touch.gestureRecognizers ?? []).map {
            "\(type(of: $0)):\($0.state.rawValue)\($0.isEnabled ? "" : ":off")"
        }.joined(separator: " ")
    }
}

extension UIApplication {
    @objc func d6_sendEvent(_ event: UIEvent) {
        for touch in event.allTouches ?? [] where touch.phase != .stationary {
            D6TouchLog.line("app \(D6TouchLog.describe(touch))")
        }
        d6_sendEvent(event)
    }
}

extension UIWindow {
    @objc func d6_sendEvent(_ event: UIEvent) {
        let touches = (event.allTouches ?? []).filter { $0.phase != .stationary }
        d6_sendEvent(event)
        for touch in touches {
            D6TouchLog.line("window \(type(of: self)) \(D6TouchLog.describe(touch)) [\(D6TouchLog.recognizers(touch))]")
        }
    }
}
#endif
