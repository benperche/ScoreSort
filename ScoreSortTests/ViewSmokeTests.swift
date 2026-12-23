//
//  ViewSmokeTests.swift
//  ScoreSortTests
//
//  Smoke tests: host each tab (and the whole ContentView) off-screen and force a
//  layout pass so SwiftUI evaluates their `body`. These don't assert behaviour —
//  they catch the class of regression the file-splitting refactors risk: a view
//  that no longer constructs (missing environment object, a crash in a subview,
//  etc.). Drag-and-drop and file panels are deliberately out of scope.
//

import Testing
import SwiftUI
import AppKit
import PDFKit
@testable import ScoreSort

@MainActor
@Suite("View smoke tests")
struct ViewSmokeTests {

    /// Hosts `view` in an off-screen NSHostingView (with every app-level environment
    /// object injected, as ContentView does) and forces layout so its `body` (and its
    /// children's) is evaluated. A construction crash fails the test.
    private func render<V: View>(_ view: V) {
        let host = NSHostingView(
            rootView: view
                .environmentObject(AppState())
                .environmentObject(RenamerManager())
                .environmentObject(EnsemblePresetStore(fileURL: nil))
                .environmentObject(StampStore(fileURL: nil))
        )
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 800)
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize
    }

    @Test("Report a Problem renders, and its crash form (#42)")
    func reportProblem() {
        render(ReportProblemView(report: ProblemReport.current(tab: "Combine PDFs", paper: "A4", entries: []),
                                 onClose: {}))
        let crash = CrashReport(date: Date(), appVersion: "1.11.0", build: "16", osVersion: "macOS 27.2.1 (26B131)",
                                model: "Mac14,2", exception: "EXC_BAD_ACCESS (SIGSEGV)", termination: nil, messages: [],
                                binaryUUID: nil, stackTitle: "Thread 0", frames: ["0  ScoreSort  0x1"], isDebugBuild: false)
        render(ReportProblemView(report: .crash(crash, earlier: 1), onClose: {}))
    }

    @Test("Combine tab renders")
    func combineTab() {
        render(CombineView(showingKeyboardHelp: .constant(false), menuState: CombineMenuState()))
    }

    @Test("Rename tab renders")
    func renameTab() {
        render(RenamerView())
    }

    @Test("Split tab renders")
    func splitTab() {
        render(SplitView())
    }

    @Test("Open In… chooser renders")
    func openChoice() {
        render(OpenChoiceView(choice: OpenChoice(url: URL(fileURLWithPath: "/tmp/Holst Score.pdf"),
                                                 options: [.split, .rotate, .stamp, .combine])) { _ in })
    }

    @Test("Split save progress sheet renders, starting, part-way and cancelling")
    func splitSaveProgress() {
        let progress = SplitSaveProgress(total: 12)
        render(SplitSaveProgressView(progress: progress))
        progress.cancel()
        render(SplitSaveProgressView(progress: progress))
    }

    @Test("Split Step 3 renders, sorting into folders and not")
    func prefixStepWithFolders() {
        let items = ["Score.pdf", "Flute 1.pdf", "Trumpet 1.pdf", "Snare Drum.pdf", "Notes.pdf"].enumerated()
            .map { PrefixItem(id: $0.offset, proposedName: $0.element, page: nil) }
        for mode in [PartFolderMode.section, .off] {
            render(PrefixOrderStepView(
                toolTitle: "Split PDF", stepLabel: "Step 3", initialItems: items,
                ensembleType: .constant(.band),
                folderSorting: PrefixFolderSorting(mode: .constant(mode)) { id, mode, ensemble in
                    partFolderName(forFileName: items[id].proposedName, mode: mode, ensemble: ensemble)
                },
                onBack: {}, onApply: { _ in }))
        }
        render(PrefixOrderStepView(toolTitle: "Bulk Part Rename", stepLabel: "Step 2", initialItems: items,
                                   ensembleType: .constant(.band), onBack: {}, onApply: { _ in }))
    }

    @Test("Suggest Names' bar renders offered and put away")
    func suggestNamesBar() {
        let suggestion = PartNameSuggestion()
        render(SuggestNamesBar(suggestion: suggestion, hasBlankNames: true, onSuggest: {}, onUndo: { _ in }))
        suggestion.dismiss()
        render(SuggestNamesBar(suggestion: suggestion, hasBlankNames: true, onSuggest: {}, onUndo: { _ in }))
    }

    @Test("Suggest Splits renders reading, with parts found, and with nothing to suggest")
    func suggestSplitsSheet() {
        let doc = PDFDocument()
        for i in 0..<3 { doc.insert(PDFPage(), at: i) }
        render(SuggestSplitsSheet(suggestion: SplitSuggestion(document: doc, ensemble: .band), onApply: { _ in }, onSplitDoublePages: {}, onClose: {}))
        let found = PartReading(pageNames: ["Horn", nil, "Trumpet 1"], pagesRead: 3,
                                parts: [SuggestedPart(startPage: 0, name: "Horn"), SuggestedPart(startPage: 2, name: "")],
                                problem: nil, method: "titles")
        render(SuggestSplitsSheet(suggestion: SplitSuggestion(total: 3, reading: found), onApply: { _ in }, onSplitDoublePages: {}, onClose: {}))
        let none = PartReading(pageNames: [nil, nil], pagesRead: 0, parts: [], problem: "ScoreSort couldn't read the pages on this Mac.", method: nil)
        render(SuggestSplitsSheet(suggestion: SplitSuggestion(total: 2, reading: none), onApply: { _ in }, onSplitDoublePages: {}, onClose: {}))
    }

    @Test("Bookmark split sheet renders")
    func bookmarkSplitSheet() {
        let offer = BookmarkOffer(sections: [BookmarkSection(startPage: 0, pageCount: 4, title: "Score"),
                                             BookmarkSection(startPage: 4, pageCount: 2, title: "")],
                                  sourceName: "First Suite")
        render(BookmarkSplitChoiceView(offer: offer, onSplitAndName: { _ in }, onSplitOnly: {}, onIgnore: {}))
    }

    @Test("Split double pages sheet renders")
    func scanSplitSheet() {
        let doc = PDFDocument()
        for i in 0..<3 { doc.insert(PDFPage(), at: i) }
        render(ScanSplitSheet(request: ScanSplitRequest(document: doc, fromLoad: true),
                              onSplit: { _ in }, onCancel: {}))
    }

    @Test("AI Assistants settings render")
    func aiAssistantsPreferences() {
        render(AIAssistantsPreferencesView())
    }

    @Test("Rotate tab renders")
    func rotateTab() {
        render(RotateView())
    }

    @Test("Stamp tab renders")
    func stampTab() {
        render(StampView())
    }

    @Test("full ContentView renders")
    func contentView() {
        render(ContentView())
    }

    @Test("About credits carry the GPL line and Sparkle's licence notice")
    func aboutCredits() {
        let text = aboutPanelCredits().string
        #expect(text.contains("GNU General Public License, version 3"))
        #expect(text.contains("Sparkle"))
        #expect(text.contains("Permission is hereby granted, free of charge"))
    }
}

@MainActor
@Suite("Stamp tab interactions")
struct StampSwitchSmokeTests {

    /// Switching the selected stamp reloads the rich-text editor from the store. This covers
    /// the construct-and-switch path; it can't observe SwiftUI's "publishing from within view
    /// updates" warning, which only appears in a running app.
    @Test("switching stamps re-renders without crashing")
    func switchingStamps() {
        let store = StampStore(fileURL: nil)
        store.stamps = [Stamp(name: "One", text: "First stamp"),
                        Stamp(name: "Two", text: "Second stamp")]
        store.selectedStampId = store.stamps[0].id

        let host = NSHostingView(
            rootView: StampView()
                .environmentObject(AppState())
                .environmentObject(RenamerManager())
                .environmentObject(EnsemblePresetStore(fileURL: nil))
                .environmentObject(store)
        )
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        host.layoutSubtreeIfNeeded()

        store.selectedStampId = store.stamps[1].id
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize

        #expect(store.selectedStamp?.name == "Two")
    }
}
