//
//  BulkRenameMenuTests.swift
//  ScoreSortTests
//
//  The menus follow Bulk Part Rename while it has files: the Score Order Sorter, which
//  publishes them otherwise, is off screen then. Hosts the real tab off-screen and drives it
//  through its own menu actions.
//

import Testing
import SwiftUI
import AppKit
@testable import ScoreSort

@MainActor
@Suite("Bulk Rename: menus")
struct BulkRenameMenuTests {

    private func wait(until done: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done()
    }

    @Test("Undo Last Rename comes on after a rename, and the sorter's menus return after Start Over")
    func menusFollow() async throws {
        let folder = temporaryFolder("bulkmenu")
        let files = ["a.pdf", "b.pdf"].map { folder.appendingPathComponent($0) }
        for file in files { writeDrawnPDF(pages: 1, size: CGSize(width: 595, height: 842), to: file) }
        // Settings of its own, so the test neither depends on nor changes the person's.
        let suite = "BulkRenameMenuTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "prefixEnabled")

        let app = AppState()
        app.selectedTab = 1
        let journal = temporaryFolder("bulkmenujournal").appendingPathComponent("last-rename.json")
        let tab = RenamerView(bulkStart: BulkRenameStart(files: files, baseName: "Ballad", journal: journal))
            .environmentObject(app).environmentObject(RenamerManager()).defaultAppStorage(defaults)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 1000, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: tab)
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        var slice: TabSlice { app.tabCommands.slice }
        func action(_ start: String) -> MenuAction? { slice.tabActions.first { $0.title.hasPrefix(start) } }

        #expect(await wait { slice.primarySave != nil })
        #expect(slice.primaryTitle == "Rename Files" && slice.clearTitle == "Clear Files")
        #expect(action("Undo Last Rename")?.isEnabled == false)     // nothing renamed yet
        #expect(action("Suggest Names")?.isEnabled == true)

        slice.primarySave?()
        #expect(await wait { slice.clearTitle == "Start Over" })
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Ballad - 1.pdf").path))
        #expect(action("Undo Last Rename")?.isEnabled == true)
        #expect(action("Show in Finder")?.isEnabled == true)
        #expect(slice.primarySave == nil)

        slice.clear?()
        #expect(await wait { action("Rescan Folder") != nil })      // the sorter's
    }

    @Test("⌘⌫ edits the text while typing, and clears otherwise")
    func commandDelete() {
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            type == .keyDown
                ? NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                   context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)
                : NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        }
        let text = NSTextView()
        #expect(textEditedByShortcut(event: event(.keyDown), responder: text) === text)
        #expect(textEditedByShortcut(event: event(.leftMouseUp), responder: text) == nil)
        #expect(textEditedByShortcut(event: event(.keyDown), responder: NSView()) == nil)
        text.isEditable = false
        #expect(textEditedByShortcut(event: event(.keyDown), responder: text) == nil)
    }
}
