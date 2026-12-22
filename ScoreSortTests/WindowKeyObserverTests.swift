//
//  WindowKeyObserverTests.swift
//  ScoreSortTests
//
//  Split hands the Edit menu its undo history only while its window has the keyboard.
//

import Testing
import AppKit
@testable import ScoreSort

/// A window whose key state the test sets, as a sheet or another app in front would.
private final class FakeKeyWindow: NSWindow {
    var hasKeyboard = false
    override var isKeyWindow: Bool { hasKeyboard }

    func setKeyboard(_ on: Bool) {
        hasKeyboard = on
        NotificationCenter.default.post(name: on ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification,
                                        object: self)
    }
}

@MainActor
@Suite("Window key observer")
struct WindowKeyObserverTests {

    /// Lets the observer's report, sent after the current update, arrive.
    private func settle() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    @Test("Follows its own window gaining and losing the keyboard, and leaving the window")
    func followsItsWindow() async {
        var reported: Bool?
        let view = WindowKeyObserver.ObserverView { reported = $0 }
        let window = FakeKeyWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                   styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let other = FakeKeyWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false

        window.contentView?.addSubview(view)
        await settle()
        #expect(reported == false)

        window.setKeyboard(true)
        await settle()
        #expect(reported == true)

        other.setKeyboard(true)            // another window's news changes nothing
        await settle()
        #expect(reported == true)

        window.setKeyboard(false)          // a sheet, Settings or another app took it
        await settle()
        #expect(reported == false)

        window.setKeyboard(true)
        view.removeFromSuperview()         // a hidden tab
        await settle()
        #expect(reported == false)
    }
}
