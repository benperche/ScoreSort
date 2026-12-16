//
//  AlertTextTests.swift
//  ScoreSortTests
//
//  Alerts stay on the screen: a long message's details scroll in a box of fixed height, and
//  Undo Rename lists files by name, grouped by reason. One undo alert once listed 18 full
//  Google Drive paths and put its OK button off the bottom of the screen.
//

import Testing
import Foundation
import AppKit
@testable import ScoreSort

@Suite("Alerts stay on the screen")
@MainActor
struct AlertTextTests {

    /// The undo that couldn't finish, as it happened: 18 parts moved from a Google Drive folder.
    private func eighteenMovedFiles() -> UndoRenameReport {
        var report = UndoRenameReport()
        let folder = "/Users/someone/Library/CloudStorage/GoogleDrive-someone@example.edu/.shortcut-targets-by-id/1swdO-ylsPVxG65YeU/HNPS Music Library/Silent Night"
        for n in (1...18).reversed() {
            let name = String(format: "%02d - Silent Night - Part %d.pdf", n, n)
            report.problems.append((name, movedSinceRenameReason, "\(folder)/\(name)"))
        }
        return report
    }

    @Test("A short message is left alone")
    func shortMessage() {
        let parts = alertMessageParts("Nothing was saved.\n\nTry again.")
        #expect(parts.summary == "Nothing was saved.\n\nTry again.")
        #expect(parts.details == nil)
    }

    @Test("A long message keeps its first paragraph and scrolls the rest")
    func longMessage() {
        let list = (1...30).map { "Part \($0).pdf: couldn’t be read." }.joined(separator: "\n")
        let parts = alertMessageParts("Stamped 2 files; 30 couldn’t be done:\n\n" + list)
        #expect(parts.summary == "Stamped 2 files; 30 couldn’t be done:")
        #expect(parts.details == list)

        // No short first paragraph: it all scrolls.
        let wall = String(repeating: "word ", count: 200)
        #expect(alertMessageParts(wall) == ("", wall))
    }

    @Test("Undo Rename lists names, not paths, grouped by reason")
    func undoSummary() {
        var report = eighteenMovedFiles()
        report.problems.append(("03 - Horn.pdf", "another file is now called “Horn.pdf”", "/x/03 - Horn.pdf"))
        let summary = undoRenameSummary(report)
        #expect(summary.title == "Couldn’t Undo the Rename")
        #expect(!summary.message.contains("/Users"))
        #expect(!summary.message.contains("example.edu"))
        #expect(summary.message.contains("19 files couldn't be put back."))
        #expect(summary.message.contains("Moved or deleted after the rename (18 files):\n18 - Silent Night - Part 18.pdf"))
        #expect(summary.message.contains("…and 13 more"))
        #expect(summary.message.contains("Another file is now called “Horn.pdf”:\n03 - Horn.pdf"))
        #expect(summary.message.contains("choose Undo Last Rename again"))
        #expect(summary.message.split(separator: "\n").count < 20)
    }

    @Test("The command line still gets every file's path")
    func commandLinePaths() {
        let report = eighteenMovedFiles()
        #expect(report.problems.allSatisfy { $0.path.hasSuffix($0.name) && $0.path.hasPrefix("/Users") })
    }

    @Test("An alert with a long list fits on a small screen")
    func alertHeight() throws {
        let long = (1...60).map { "\($0) - Silent Night - A Rather Long Part Name.pdf: moved or deleted" }.joined(separator: "\n")
        for message in ["Put back 0 files.\n\n" + long, undoRenameSummary(eighteenMovedFiles()).message] {
            let alert = NSAlert()
            alert.messageText = "Couldn’t Undo the Rename"
            setMessage(message, on: alert)
            alert.addButton(withTitle: "OK")
            alert.layout()
            // A 13-inch MacBook Air's screen is about 800 points high, less the menu bar.
            #expect(alert.window.frame.height < 600)
        }
        // A long message has its box; a short one doesn't.
        let withList = NSAlert()
        setMessage("Put back 0 files.\n\n" + long, on: withList)
        let box = try #require(withList.accessoryView as? NSScrollView)
        #expect(box.frame.height <= 240)
        #expect((box.documentView as? NSTextView)?.string == long)
        let short = NSAlert()
        setMessage("Saved.", on: short)
        #expect(short.accessoryView == nil && short.informativeText == "Saved.")
    }
}
