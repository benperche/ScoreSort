//
//  AlertText.swift
//  ScoreSort
//
//  Keeping alerts on the screen. An NSAlert grows to fit its text and never scrolls, so a
//  message listing many files (an undo that couldn't finish, a batch where some files failed)
//  once made an alert taller than the screen, with its buttons off the bottom. A long message
//  is therefore split: its first paragraph stays as the alert's text, and the rest goes in a
//  scrolling box of fixed height (`showNSAlert` and friends, via `setMessage(_:on:)`).
//
//  No view state; unit-tested directly.
//

import Foundation

/// The longest message shown as plain alert text: about what fits comfortably on a small
/// laptop screen in an alert's narrow column.
nonisolated let alertMessageMaximumLength = 500
nonisolated let alertMessageMaximumLines = 12

/// `message` as an alert shows it: `summary` as the alert's own text, and `details` — only for
/// a long message — in a scrolling box under it. The summary is the first paragraph when that
/// is short; otherwise there's none and the whole message scrolls.
nonisolated func alertMessageParts(_ message: String) -> (summary: String, details: String?) {
    let lines = message.split(separator: "\n", omittingEmptySubsequences: false).count
    guard message.count > alertMessageMaximumLength || lines > alertMessageMaximumLines else {
        return (message, nil)
    }
    if let breakRange = message.range(of: "\n\n") {
        let first = String(message[..<breakRange.lowerBound])
        let rest = String(message[breakRange.upperBound...]).trimmingCharacters(in: .newlines)
        if first.count <= 300 && !first.contains("\n") && !rest.isEmpty {
            return (first, rest)
        }
    }
    return ("", message)
}
