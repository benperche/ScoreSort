//
//  SplitListFollowsPageTests.swift
//  ScoreSortTests
//
//  Step 1's output-files list scrolls to keep the file you're on in view. Hosts the real list
//  off-screen and moves through the pages on its model, as the arrow keys do.
//

import Testing
import SwiftUI
import AppKit
@testable import ScoreSort

@MainActor
@Suite("Split: the file list follows the page")
struct SplitListFollowsPageTests {

    /// Checks every 50 ms, for up to 5 s, whether something has happened yet.
    private func wait(until done: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done()
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    @Test("Going past the bottom of the list scrolls it; a file already in view doesn't")
    func listFollows() async throws {
        let url = temporaryFolder("listfollows").appendingPathComponent("Set.pdf")
        writeDrawnPDF(pages: 40, size: CGSize(width: 595, height: 842), to: url)
        let model = SplitModel()
        model.load(from: url)
        model.applyStride()                         // every 2 pages: 20 files
        let host = NSHostingView(rootView: SplitOutputFilesList(
            model: model, onFixBookletOrder: { _ in }, onRepeatBookletOrder: { _, _ in }, onUse: {}))
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 460, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        #expect(await wait { (scrollView(in: host)?.documentView?.frame.height ?? 0) > 600 })
        let list = try #require(scrollView(in: host))
        var visible: NSRect { list.contentView.bounds }
        var height: CGFloat { list.documentView?.frame.height ?? 0 }
        let top = visible.minY

        // The second file is already in view: the list stays put.
        model.goToNextFile()
        try await Task.sleep(for: .milliseconds(500))
        #expect(visible.minY == top)

        // One file at a time to the last: the list ends at its bottom.
        while model.currentFileIndex != 19 {
            model.goToNextFile()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await wait { visible.maxY > height - 5 })

        // The middle, by page: that file's card is in view.
        model.goToPreviousPage(toFirst: true)
        #expect(await wait { visible.minY < top + 5 })
        model.currentPage = 21
        let card = height / 20
        #expect(await wait { visible.minY <= card * 10 + 5 && visible.maxY >= card * 11 - 5 })
    }
}
