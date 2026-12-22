//
//  SupportingTypes.swift
//  ScoreSort
//
//  Small shared pieces: `Unchecked` (Sendable wrapper), `PDFAlertHandler`, the alert helpers
//  (`showNSAlert`, `setMessage`, `confirmNSAlert`), rotation enums and small extensions.
//  Moved out of the main file (ScoreSortApp.swift) in #16; one module, so nothing imports it.
//

import SwiftUI
@preconcurrency import PDFKit
import UniformTypeIdentifiers
import Combine

// MARK: - Sendable utilities

/// Wraps a non-Sendable value so it can be safely captured in a @Sendable closure.
/// Use only where you can guarantee the underlying object is actually thread-safe
/// (e.g. PDFKit types, which Apple uses from background threads despite not being
/// formally marked Sendable).
final class Unchecked<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
    // Explicit deinit prevents a Swift compiler crash in Release mode where
    // EarlyPerfInliner hits an internal assertion on the synthesised deinit
    // of a generic @unchecked Sendable class.
    deinit {}
}

// MARK: - Supporting Types

/// Completion handler for PDF save/export operations. Called with a title, message, and
/// a flag indicating whether the operation failed. The caller is responsible for presenting
/// the alert — managers never show UI directly.
typealias PDFAlertHandler = (_ title: String, _ message: String, _ isError: Bool) -> Void

extension Binding {
    /// The same binding, but committing on the next runloop turn rather than during the current
    /// view update.
    ///
    /// A segmented `Picker` commits its selection *while the view is updating*. If that writes to
    /// an `@Published` property — worse, one whose `didSet` republishes other properties or kicks
    /// off work — SwiftUI logs "Publishing changes from within view updates is not allowed, this
    /// will cause undefined behavior", once per publish. Deferring the write by a turn moves it
    /// out of the update pass, which is what the warning is asking for.
    func deferredCommit() -> Binding<Value> {
        Binding(get: { wrappedValue },
                set: { newValue in DispatchQueue.main.async { wrappedValue = newValue } })
    }
}

/// Runs `work` once the current view update is over. SwiftUI calls `onKeyPress` handlers inside
/// an update, so a key that changes an `@Published` property there logs "Publishing changes from
/// within view updates is not allowed", once per property. Decide `.handled` or `.ignored`
/// straight away and make the change in here.
func afterViewUpdate(_ work: @escaping () -> Void) {
    DispatchQueue.main.async { work() }
}

/// Convenience wrapper so call sites don't repeat the NSAlert boilerplate. Every alert is
/// noted for Report a Problem (`DiagnosticLog`, names hidden).
func showNSAlert(title: String, message: String, isError: Bool) {
    DiagnosticLog.shared.record(isError ? .problem : .note, title: title, message: message)
    let alert = NSAlert()
    alert.messageText = title
    setMessage(message, on: alert)
    alert.alertStyle = isError ? .critical : .informational
    alert.addButton(withTitle: "OK")
    alert.runModal()
}

/// Puts `message` on `alert`, keeping the alert on the screen: a long message's first paragraph
/// stays as the alert's text and the rest scrolls in a box of fixed height
/// (`alertMessageParts`). Every alert with a message that can grow — a list of files — should
/// be given its text this way, never through `informativeText` directly.
func setMessage(_ message: String, on alert: NSAlert) {
    let parts = alertMessageParts(message)
    alert.informativeText = parts.summary
    guard let details = parts.details else { return }

    let width: CGFloat = 400
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 200))
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .bezelBorder

    let text = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 200))
    text.string = details
    text.isEditable = false
    text.isSelectable = true
    text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    text.textColor = .labelColor
    text.textContainerInset = NSSize(width: 6, height: 6)
    text.isVerticallyResizable = true
    text.isHorizontallyResizable = false
    text.autoresizingMask = [.width]
    text.textContainer?.widthTracksTextView = true
    text.setAccessibilityLabel("Details")
    scroll.documentView = text

    // Only as tall as the text needs, up to a height that leaves the buttons on any screen.
    if let container = text.textContainer, let layout = text.layoutManager {
        layout.ensureLayout(for: container)
        let needed = layout.usedRect(for: container).height + 2 * text.textContainerInset.height + 4
        scroll.frame.size.height = min(240, max(60, ceil(needed)))
    }
    alert.accessoryView = scroll
}

/// Two-button confirmation for an irreversible action. Returns true if the user confirms.
/// The confirm button is marked destructive so it reads red, and Escape cancels.
func confirmNSAlert(title: String, message: String, confirmTitle: String) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    setMessage(message, on: alert)
    alert.alertStyle = .warning
    let confirmButton = alert.addButton(withTitle: confirmTitle)
    confirmButton.hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
}

enum RotationMode {
    case odd
    case even
    case none
}

enum RotationAngle: Int {
    case none = 0
    case rotate90 = 90
    case rotate180 = 180
    case rotate270 = 270
    
    var degrees: Int {
        self.rawValue
    }
}

extension String {
    /// The string with its first letter in capitals ("before, page 2" → "Before, page 2").
    func capitalizingFirstLetter() -> String { prefix(1).uppercased() + dropFirst() }
}
