//
//  WindowKeyObserver.swift
//  ScoreSort
//
//  Tells a view whether its own window has the keyboard.
//

import SwiftUI
import AppKit

/// Reports whether the window this view sits in is the key window: false while a sheet or
/// panel is up over it, while Settings is in front, and while another app is. Put it in a
/// `.background`. It reports after the current view update, so the callback can set state.
struct WindowKeyObserver: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView(onChange: onChange) }
    func updateNSView(_ view: ObserverView, context: Context) { view.onChange = onChange }

    final class ObserverView: NSView {
        var onChange: (Bool) -> Void

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        /// Also called with no window when a TabView takes a hidden tab out of its window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                center.addObserver(self, selector: #selector(keyChanged),
                                   name: NSWindow.didBecomeKeyNotification, object: window)
                center.addObserver(self, selector: #selector(keyChanged),
                                   name: NSWindow.didResignKeyNotification, object: window)
            }
            keyChanged()
        }

        @objc private func keyChanged() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onChange(self.window?.isKeyWindow ?? false)
            }
        }
    }
}
