//
//  SplitView.swift
//  ScoreSort
//
//  Split PDF tab — Step 1 (SplitView) plus its Step-1 machinery: booklet-reorder
//  UI, the booklet-order sheet and the split controls section. The "Split Double
//  Pages" sheet is in ScanSplitSheet.swift. The document and Step 1's state (splits,
//  skips, names, undo) are `SplitModel`, in SplitModel.swift.
//  Pure split maths live in Logic/SplitLogic.swift.
//

import SwiftUI
@preconcurrency import PDFKit
import UniformTypeIdentifiers
import Combine

// MARK: - Split View
private enum SplitStage { case split, naming, prefix, summary }

// MARK: - Booklet Reorder Helpers

/// A pending request to reorder the pages of one output-file segment.
struct BookletFixRequest: Identifiable {
    let id = UUID()
    let fileIndex: Int
    /// Absolute page indices (in the full document) that form this file segment, sorted.
    let pages: [Int]
    /// A snapshot of the document at the time the request was created.
    let document: PDFDocument
}

struct SplitView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var stampStore: StampStore
    /// The document and Step 1's split state, with the operations that change them
    /// (`Split/SplitModel.swift`). The view keeps what's on screen: stages, sheets, banners, keys.
    @StateObject private var model = SplitModel()
    @State private var splitStage: SplitStage = .split
    /// Shared pan offset for all naming-stage previews (PDF points from the default top-left position).
    /// Reset whenever a new PDF is loaded so it always starts at the instrument-name corner.
    @State private var previewOffset: CGPoint = .zero
    @State private var prefixItems: [PrefixItem] = []
    /// Incremented each time we enter the prefix stage so SwiftUI creates a fresh
    /// PrefixOrderStepView rather than reusing the old one with stale @State.
    @State private var prefixRoundID: Int = 0
    @State private var summaryNames: [String] = []
    @State private var pendingFolderURL: URL? = nil
    /// Page pictures drawn ahead, so the page and its labels change together.
    @State private var previewLoader = PagePreviewLoader()
    /// Whether the main window has the keyboard: not a sheet over it, Settings or another app.
    @State private var windowIsKey = false
    /// Retained reference to the local NSEvent monitor that handles the delete key.
    @State private var splitViewKeyMonitor: Any?
    /// Non-nil when the "this PDF has bookmarks" sheet should be presented.
    @State private var bookmarkOffer: BookmarkOffer? = nil
    /// Non-nil when the "Split Double Pages" sheet should be presented — offered on opening
    /// a scan of double pages (A3 sheets, or an overhead scanner's mix of spreads and
    /// single pages), or chosen from the menu.
    @State private var scanSplitRequest: ScanSplitRequest? = nil
    /// Shows a gentle hint banner when a PDF looks like an A3 scan but didn't trigger auto-detection.
    @State private var a3HintVisible = false
    /// Shows a brief tip banner after a scan's double pages are split.
    @State private var a3SplitNoticeVisible = false
    @State private var scanSplitNotice: AttributedString = ""
    /// Shows a brief tip banner after the first booklet fix, pointing to the per-card redo icon.
    @State private var bookletRedoNoticeVisible = false
    /// Non-nil when the "Fix Booklet Order" sheet should be presented.
    @State private var bookletFixRequest: BookletFixRequest? = nil
    /// A save in progress (the files are written in the background behind its sheet).
    @State private var saveProgress: SplitSaveProgress? = nil
    /// Suggest Splits (#17), while its sheet is up.
    @State private var splitSuggestion: SplitSuggestion? = nil
    /// The bar offering Suggest Splits was put away, for this PDF.
    @State private var suggestBarDismissed = false
    @FocusState private var isViewFocused: Bool
    @AppStorage("filenameSeparator") private var filenameSeparator: String = " - "
    @AppStorage("prefixEnabled") private var prefixEnabled: Bool = true
    @AppStorage("prefixEnsembleType") private var prefixEnsembleType: EnsembleType = .band
    /// When on, the original PDF is moved to the Trash after the split files are written.
    /// Persisted so users who always want it don't re-tick every time; it's recoverable
    /// (Trash, not permanent delete) and the summary screen confirms when it happened.
    @AppStorage("deleteSourceAfterSplit") private var deleteSourceAfterSplit: Bool = false
    /// "Sort into folders" (Step 2's menu). One remembered setting, shared with the Renamer and
    /// Settings ▸ Renamer: it stays as last chosen, across pieces and launches.
    @AppStorage(PartFolderMode.defaultsKey) private var partFolderMode: PartFolderMode = .off
    @AppStorage(PartFolderMode.numberedDefaultsKey) private var numberedFolders: Bool = false
    @AppStorage("splitStampEnabled") private var stampEnabled: Bool = false
    @AppStorage("splitStampScope") private var stampScope: StampScope = .firstPageOfEachPart
    /// Set true after a successful save when the source file was actually trashed, so the
    /// summary screen can confirm it. Reset whenever a new save round begins.
    @State private var sourceWasTrashed = false

    var body: some View {
        // Every way a PDF arrives — whichever stage is on screen — goes through `openFile`,
        // which has the model start afresh and brings the flow back to Step 1, so no names
        // from an earlier file can bleed into naming or later. (The reset used to be an
        // `onChange` of the document here, told apart from in-place rebuilds by flags.)
        Group {
            switch splitStage {
            case .summary:
                RenameSummaryView(
                    finalNames: summaryNames,
                    outputFolderURL: pendingFolderURL,
                    sourceTrashedNote: sourceWasTrashed ? "Original moved to the Trash." : nil,
                    onStartOver: {
                        clearFile()
                    }
                )
                // Drop a new PDF here to restart without clicking Start Over — opening a
                // document resets the whole flow.
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in handleSummaryPDFDrop(providers) }
            case .prefix:
                PrefixOrderStepView(
                    toolTitle: "Split PDF",
                    stepLabel: "Step 3",
                    initialItems: prefixItems,
                    ensembleType: $prefixEnsembleType,
                    folderSorting: PrefixFolderSorting(mode: $partFolderMode, numbered: numberedFolders) { id, mode, ensemble in
                        defaultPartFolder(forFile: id, mode: mode, ensemble: ensemble)
                    },
                    onBack: { splitStage = .naming },
                    onApply: { orderedItems in
                        applyPrefixAndSaveSplit(orderedItems: orderedItems)
                    }
                )
                .id(prefixRoundID)
            case .naming:
                if let document = model.document {
                    SplitNamingStageView(
                        pdfDocument: document,
                        fileSizes: model.fileSizes,
                        skippedPages: model.skippedPages,
                        skippedFileIndices: model.skippedFileIndices,
                        baseFileName: $model.baseFileName,
                        customFileNames: $model.customFileNames,
                        previewOffset: $previewOffset,
                        pagesRebuilt: model.documentRebuilt,
                        partFolderMode: $partFolderMode,
                        onBack: { splitStage = .split },
                        onClear: {
                            splitStage = .split
                            clearFile()
                        },
                        onSave: { saveSplitPDF() }
                    )
                }
            case .split:
                splitStageBody
            }
        }
        // Files opened from Finder or the Dock (#21), handed over by AppState.
        .onAppear { takePendingOpen() }
        .onChange(of: appState.pendingOpen?.id) { takePendingOpen() }
        .onAppear { DispatchQueue.main.async { syncTabCommands() } }
        .onChange(of: menuInputs) { DispatchQueue.main.async { syncTabCommands() } }
        .background(WindowKeyObserver { windowIsKey = $0 })
        .sheet(item: $saveProgress) { progress in
            SplitSaveProgressView(progress: progress)
        }
        .sheet(item: $splitSuggestion) { suggestion in
            SuggestSplitsSheet(
                suggestion: suggestion,
                onApply: { parts in
                    splitSuggestion = nil
                    model.applySuggestedParts(parts)
                    isViewFocused = true
                },
                onSplitDoublePages: {
                    splitSuggestion = nil
                    // One sheet at a time: let this one finish dismissing first.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { requestScanSplit() }
                },
                onClose: {
                    // One part, or nothing readable: no point offering it again.
                    if suggestion.reading != nil && suggestion.parts == nil { suggestBarDismissed = true }
                    splitSuggestion = nil
                }
            )
        }
        .sheet(item: $scanSplitRequest) { request in
            ScanSplitSheet(
                request: request,
                onSplit: { choice in
                    scanSplitRequest = nil
                    applyScanSplit(choice, to: request.document)
                },
                onCancel: {
                    scanSplitRequest = nil
                    // Offered on opening: carry on to the bookmark prompt, one sheet at a
                    // time — let this one finish dismissing first.
                    if request.fromLoad {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { offerBookmarksIfAny() }
                    }
                }
            )
        }
        .sheet(item: $bookmarkOffer) { offer in
            BookmarkSplitChoiceView(
                offer: offer,
                onSplitAndName: { style in
                    bookmarkOffer = nil
                    model.applyBookmarks(offer.sections, nameStyle: style)
                },
                onSplitOnly: {
                    bookmarkOffer = nil
                    model.applyBookmarks(offer.sections, nameStyle: nil)
                },
                onIgnore: { bookmarkOffer = nil }
            )
        }
        .sheet(item: $bookletFixRequest) { req in
            let n = req.pages.count
            let matchCount = model.fileSizes.filter { $0 == n }.count
            BookletOrderSheet(
                request: req,
                matchingFileCount: matchCount,
                onApply: { order in
                    bookletFixRequest = nil
                    applyBookletOrder(pages: req.pages, order: order)
                },
                onApplyToAll: matchCount > 1 ? { order in
                    bookletFixRequest = nil
                    model.applyBookletOrderToAllMatchingFiles(order: order, n: n)
                } : nil,
                onCancel: { bookletFixRequest = nil }
            )
        }
    }

    private static let suggestSplitsHelp = "Read the part names at the tops of the pages and suggest where each part starts. This happens on your Mac"

    /// Offer Suggest Splits across the top until the PDF is split. Pages that may still be two
    /// to a sheet need cutting first, so that hint goes before it.
    private var showsSuggestBar: Bool {
        model.document != nil && model.totalPages > 1 && model.numberOfFiles == 1
            && !suggestBarDismissed && !a3HintVisible
    }

    @ViewBuilder
    private var splitStageBody: some View {
        VStack(spacing: 0) {
            // Top toolbar
            HStack {
                // Title on one line with the step beneath it — as one string it wrapped to
                // two lines and squeezed the buttons.
                VStack(alignment: .leading, spacing: 1) {
                    Text("Split PDF")
                        .font(.title2)
                        .fontWeight(.semibold)
                    if model.document != nil {
                        Text("Step 1 — set split points")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .fixedSize()

                Spacer()

                if model.document != nil {
                    // The bar below has the button while nothing is split yet.
                    if !showsSuggestBar {
                        Button(action: { requestSuggestedSplits() }) {
                            Label("Suggest Splits", systemImage: "text.viewfinder")
                        }
                        .help(Self.suggestSplitsHelp)
                    }

                    StampMenuButton(isEnabled: $stampEnabled, scope: $stampScope)

                    // These correct how a scan came in, and are occasional, so they share one
                    // pull-down instead of permanent buttons.
                    Menu {
                        Button("Split Double Pages\u{2026}") { requestScanSplit() }
                        Button("Fix Booklet Order") { requestBookletFix() }
                            .disabled(!model.canFixBookletOrder)
                        Button("Swap Page with Next (S)") { model.swapCurrentPageWithNext() }
                            .disabled(!model.canSwapWithNext)
                    } label: {
                        Label("Fix Scan", systemImage: "wrench.and.screwdriver")
                    }
                    .fixedSize()
                    .help("Cut two-page scans into single pages, correct booklet scanning order, or swap two pages")

                    Button(action: { clearFile() }) {
                        Label("Clear File", systemImage: "xmark.circle.fill")
                    }
                    .help("Remove the current file and start over (⌘⌫)")
                }
            }
            .padding()
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            if a3HintVisible {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.split.2x1")
                        .foregroundColor(.secondary)
                    Text("This looks like it might be a scan of double pages — two pages side by side.")
                        .font(.callout)
                        .foregroundColor(.secondary)
                    Button("Split Double Pages…") {
                        withAnimation { a3HintVisible = false }
                        requestScanSplit()
                    }
                    .buttonStyle(.borderless)
                    .font(.callout)
                    Spacer()
                    Button { withAnimation(.easeInOut(duration: 0.2)) { a3HintVisible = false } }
                        label: { Image(systemName: "xmark").foregroundColor(.secondary).accessibilityLabel("Dismiss") }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(Color(NSColor.windowBackgroundColor))
                .overlay(Rectangle().frame(height: 1).foregroundColor(Color.secondary.opacity(0.2)), alignment: .bottom)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if showsSuggestBar {
                SuggestionBar(text: "Several parts in one PDF? ScoreSort can read the part names, find where each part starts, and name them for you.") {
                    Button("Suggest Splits") { requestSuggestedSplits() }
                        .buttonStyle(.borderedProminent)
                        .help(Self.suggestSplitsHelp)
                    BarDismissButton { withAnimation(.easeInOut(duration: 0.2)) { suggestBarDismissed = true } }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if a3SplitNoticeVisible {
                HStack(spacing: 8) {
                    Image(systemName: "scissors")
                        .foregroundColor(.orange)
                    Text(scanSplitNotice)
                        .font(.callout)
                    Spacer()
                    Button { withAnimation(.easeInOut(duration: 0.2)) { a3SplitNoticeVisible = false } }
                        label: { Image(systemName: "xmark").foregroundColor(.secondary).accessibilityLabel("Dismiss") }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.08))
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if bookletRedoNoticeVisible {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.stack.badge.play")
                        .foregroundColor(.accentColor)
                    Text("Booklet order saved — tap **⬚▶** on any matching file card to apply the same order instantly")
                        .font(.callout)
                    Spacer()
                    Button { withAnimation(.easeInOut(duration: 0.2)) { bookletRedoNoticeVisible = false } }
                        label: { Image(systemName: "xmark").foregroundColor(.secondary).accessibilityLabel("Dismiss") }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.08))
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Main content area
            if let document = model.document {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        // Left: Page preview and controls
                        VStack(spacing: 16) {
                            // Page navigation and controls
                            SplitControlsSection(
                                currentPage: $model.currentPage,
                                splitMarkers: model.splitMarkers,
                                fileSizes: model.fileSizes,
                                totalPages: model.totalPages,
                                skippedPages: model.skippedPages,
                                skipMode: $model.skipMode,
                                onToggleMarker: { model.toggleSplitAt(page: model.currentPage) },
                                onSkipCurrentFile: {
                                    if let fi = model.pageToFileMapping[model.currentPage] {
                                        model.toggleSkipFiles([fi])
                                    }
                                },
                                onSkipCurrentPage: { model.toggleSkipPage(model.currentPage) }
                            )

                            Divider()

                            // Preview
                            PDFPageView(
                                page: document.page(at: model.currentPage),
                                rotation: 0,
                                stamp: previewStamp(on: model.currentPage),
                                loader: previewLoader,
                                nearby: model.likelyNextPages.compactMap { index in
                                    document.page(at: index).map { .init(page: $0, stamp: previewStamp(on: index)) }
                                }
                            )
                            .onChange(of: document) { previewLoader.removeAll() }
                            .onDisappear { previewLoader.removeAll() }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                isViewFocused = true
                            }
                        }
                        .frame(width: geometry.size.width * 0.5)
                        .focusable()
                        .focused($isViewFocused)
                        
                        Divider()
                        
                        // Right: Stride controls + file preview
                        VStack(alignment: .leading, spacing: 12) {
                            SplitPatternBox(model: model)

                            // ── Output files list ─────────────────────────────
                            let skippedCount = model.numberOfFiles - model.activeFileCount
                            Group {
                                if skippedCount > 0 {
                                    Text("Output Files (\(model.activeFileCount) active · \(skippedCount) skipped)")
                                        .font(.headline)
                                } else {
                                    Text("Output Files (\(model.numberOfFiles))")
                                        .font(.headline)
                                }
                            }

                            SplitOutputFilesList(
                                model: model,
                                onFixBookletOrder: { bookletFixRequest = $0 },
                                onRepeatBookletOrder: { applyBookletOrder(pages: $0, order: $1) },
                                onUse: { isViewFocused = true }
                            )

                            // Action button
                            HStack {
                                Spacer()
                                Button(action: { splitStage = .naming }) {
                                    Label("Next: Name Files", systemImage: "arrow.right.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                .disabled(!model.canContinueToNaming)
                            }
                        }
                        .padding()
                        .frame(width: geometry.size.width * 0.5)
                    }
                    .onKeyPress { press in
                        guard appState.selectedTab == 2 else { return .ignored }   // Split tab only
                        // Every change waits for `afterViewUpdate`: the model is published.
                        switch press.key {
                        case .leftArrow:
                            // The selection follows whichever file the page lands in.
                            afterViewUpdate { model.goToPreviousPage(toFirst: press.modifiers.contains(.command)) }
                            return .handled
                        case .rightArrow:
                            afterViewUpdate { model.goToNextPage(toLast: press.modifiers.contains(.command)) }
                            return .handled
                        case .downArrow:
                            afterViewUpdate { model.goToNextFile(extendingSelection: press.modifiers.contains(.shift)) }
                            return .handled
                        case .upArrow:
                            afterViewUpdate { model.goToPreviousFile(extendingSelection: press.modifiers.contains(.shift)) }
                            return .handled
                        case .space:
                            afterViewUpdate {
                                if model.currentPage > 0 { model.toggleSplitAt(page: model.currentPage) }
                            }
                            return .handled
                        case .return:
                            // Advance to naming (same gate as the "Next: Name Files" button).
                            if model.canContinueToNaming {
                                afterViewUpdate { splitStage = .naming }
                                return .handled
                            }
                            return .ignored
                        default:
                            // S — swap current page with the next one
                            if press.characters == "s" || press.characters == "S" {
                                afterViewUpdate { model.swapCurrentPageWithNext() }
                                return .handled
                            }
                            // R — re-apply stride from the current page to the end
                            if press.characters == "r" || press.characters == "R" {
                                afterViewUpdate { model.restrideFromCurrentPage() }
                                return .handled
                            }
                            // 1–9 — the stride, ready for R
                            if press.modifiers.isDisjoint(with: [.command, .option, .control]),
                               let stride = SplitModel.stride(forKey: press.characters) {
                                afterViewUpdate { model.stride = stride }
                                return .handled
                            }
                            return .ignored
                        }
                    }
                }
            } else {
                // No PDF loaded - show drop zone
                DropZoneView(pdfManager: model.pdfManager,
                             subtitle: "Divide a large PDF — e.g. a complete bound scan of all parts — into separate instrument files",
                             onOpen: { openFile($0) })
            }
        }
        .focused($isViewFocused)
        .onAppear {
            isViewFocused = true
            // SwiftUI's onKeyPress doesn't reliably fire for the delete/backspace key
            // on macOS — the system routes it through a different responder path first.
            // A local NSEvent monitor catches it at the app level before that happens.
            splitViewKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                // Only act while the Split tab is the one on screen — this app-global
                // monitor would otherwise fire on other tabs (it stays installed because
                // TabView keeps hidden tabs mounted).
                guard appState.selectedTab == 2 else { return event }
                // Nor from a sheet on top (an open/save panel, Split Double Pages…):
                // ⌫ there must not skip pages behind it.
                if NSApp.keyWindow?.isSheet == true { return event }
                // Don't steal keys from text fields (stride stepper, name fields, etc.)
                let inTextField = NSApp.keyWindow?.firstResponder is NSTextView
                // ⌘Z / ⌘⇧Z — undo/redo Step-1 split edits. Edit ▸ Undo / Redo do the same
                // (`slice.undo`), but a key caught here never bonks with nothing to undo.
                if !inTextField, event.keyCode == 6, event.modifierFlags.contains(.command) {
                    DispatchQueue.main.async {
                        if event.modifierFlags.contains(.shift) { self.model.redo() } else { self.model.undo() }
                    }
                    return nil
                }
                guard event.keyCode == 51 || event.keyCode == 117 else { return event }
                // ⌘⌫ is File ▸ Clear File: let it through to the menu. This monitor runs
                // before menu shortcuts, so without this it skipped a page instead.
                if event.modifierFlags.contains(.command) { return event }
                if inTextField { return event }
                DispatchQueue.main.async { self.model.toggleSkipForDeleteKey() }
                return nil  // consume — prevents the system bonk
            }
        }
        .onDisappear {
            if let m = splitViewKeyMonitor { NSEvent.removeMonitor(m) }
            splitViewKeyMonitor = nil
        }
    } // end splitStageBody
    
    private func openPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.title = "Select PDF"
        beginPanelSheet(panel) { response in
            if response == .OK, let url = panel.url { openFile(url) }
        }
    }

    /// Publishes the Split tab's actions to the menu bridge while Split is active.
    /// The primary action + tab actions are contextual to the current step.
    /// Loads files opened from Finder or the Dock when they're meant for this tab (#21).
    private func takePendingOpen() {
        guard let urls = appState.takePendingOpen(for: .split) else { return }
        if let url = urls.first { openFile(url) }
    }

    /// Everything the menus depend on; a change to any of it runs `syncTabCommands()`.
    private struct MenuInputs: Equatable {
        let tab: Int
        let stage: SplitStage
        let document: PDFDocument?
        let fileSizes: [Int]
        let skippedPages: Set<Int>
        let canUndo, canRedo, canSwap, windowIsKey: Bool
    }

    private var menuInputs: MenuInputs {
        MenuInputs(tab: appState.selectedTab, stage: splitStage, document: model.document,
                   fileSizes: model.fileSizes, skippedPages: model.skippedPages,
                   canUndo: model.canUndo, canRedo: model.canRedo, canSwap: model.canSwapWithNext,
                   windowIsKey: windowIsKey)
    }

    private func syncTabCommands() {
        guard appState.selectedTab == 2 else { return }
        let loaded = model.document != nil
        var slice = TabSlice()
        slice.openTitle  = "Choose PDF\u{2026}"
        slice.open       = { openPDF() }
        slice.clearTitle = "Clear File"
        slice.clear      = loaded ? { clearFile() } : nil

        switch splitStage {
        case .split:
            // Not while a sheet or Settings has the keyboard: ⌘Z there belongs to its fields.
            if windowIsKey { slice.undo = model.undoCommands }
            let canProceed = loaded && model.canContinueToNaming
            slice.primaryTitle = "Continue to Naming"
            slice.primarySave  = canProceed ? { splitStage = .naming } : nil
            // Always list the actions (disabled until a PDF is loaded) so the menu
            // shows what's possible even in the empty state.
            slice.tabActions = [
                MenuAction(title: "Suggest Splits\u{2026}", isEnabled: loaded, perform: { requestSuggestedSplits() }),
                MenuAction(title: "Split Double Pages\u{2026}", isEnabled: loaded, perform: { requestScanSplit() }),
                MenuAction(title: "Fix Booklet Order", isEnabled: loaded && model.canFixBookletOrder, perform: { requestBookletFix() }),
                MenuAction(title: "Swap Page with Next", isEnabled: model.canSwapWithNext, perform: { model.swapCurrentPageWithNext() }),
                MenuAction(title: "Use Bookmarks\u{2026}", isEnabled: loaded && !model.documentBookmarks.isEmpty, perform: { offerBookmarksIfAny() }),
                MenuAction(title: "Clear All Splits", isEnabled: loaded && !model.splitMarkers.isEmpty, perform: { model.clearAllSplits() }),
            ]
        case .naming:
            slice.primaryTitle = "Save Split Files"
            slice.primarySave  = { saveSplitPDF() }
            slice.tabActions   = [MenuAction(title: "Back to Split", perform: { splitStage = .split })]
        case .prefix:
            slice.tabActions = [MenuAction(title: "Back to Naming", perform: { splitStage = .naming })]
        case .summary:
            // Start Over is the "clear" action here — reuse ⌘⌫ (File ▸ Start Over).
            slice.clearTitle = "Start Over"
            slice.clear = { clearFile() }
        }

        // Show in Finder — reveal the output folder on the summary, else the source file.
        let revealTarget = (splitStage == .summary ? pendingFolderURL : nil) ?? model.sourceURL
        slice.tabActions.append(MenuAction(title: "Show in Finder", key: KeyEquivalent("f"), modifiers: [.command, .shift],
                                           isEnabled: revealTarget != nil, perform: { revealInFinder(revealTarget) }))
        appState.tabCommands.slice = slice
    }

    /// If the "Move original to Trash after splitting" option is on, moves the loaded
    /// source file to the Trash. Returns true if a file was actually trashed. Called only
    /// after the split files have been written successfully, so the original is never
    /// removed before its replacements exist. Failures are surfaced but non-fatal.
    private func trashSourceFileIfRequested() -> Bool {
        guard deleteSourceAfterSplit, let url = model.sourceURL else { return false }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return true
        } catch {
            showNSAlert(title: "Couldn't Move Original to Trash",
                        message: "The split files were saved, but the original file could not be moved to the Trash:\n\n\(error.localizedDescription)",
                        isError: true)
            return false
        }
    }

    /// Loads a PDF dropped on the "done" summary screen, restarting the split flow.
    /// `openFile` resets all split state (and re-runs the double-page check), so no extra
    /// cleanup is needed here.
    private func handleSummaryPDFDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url = url else { return }
            DispatchQueue.main.async {
                if url.pathExtension.lowercased() == "pdf" {
                    openFile(url)
                } else {
                    showNSAlert(title: "Unsupported File Type",
                                message: "This tab only accepts PDF files.",
                                isError: true)
                }
            }
        }
        return true
    }

    /// The stamp job to burn into each output file, or nil when stamping is switched off.
    private var activeStampJob: StampJob? {
        guard stampEnabled, let stamp = stampStore.selectedStamp else { return nil }
        return StampJob(stamp: stamp, scope: stampScope)
    }

    /// The stamp to show on the Step 1 preview — only when the page on screen is one that
    /// will actually be stamped, so the preview doesn't promise a stamp that never arrives.
    /// A page that's being skipped isn't written at all, so it gets nothing either.
    private func previewStamp(on page: Int) -> Stamp? {
        guard let job = activeStampJob, !model.skippedPages.contains(page) else { return nil }
        switch job.scope {
        case .everyPage:
            return job.stamp
        case .firstPageOfEachPart:
            // Page 0 starts the first file; every split marker starts another.
            let startsAPart = page == 0 || model.splitMarkers.contains(page)
            return startsAPart ? job.stamp : nil
        }
    }

    func saveSplitPDF() {
        guard let document = model.document,
              model.canContinueToNaming, saveProgress == nil else { return }

        if prefixEnabled {
            // Go straight to Step 3 — folder picker comes after the user confirms order.
            // Only include files that have at least one non-skipped page.
            var items: [PrefixItem] = []
            var pagePos = 0
            for fileIndex in 0..<model.fileSizes.count {
                let fileSize = model.fileSizes[fileIndex]
                if !model.isFileFullySkipped(fileIndex) {
                    let proposed = splitOutputFileName(base: model.baseFileName, separator: filenameSeparator,
                                                       suffix: model.customFileNames[fileIndex] ?? "", fileIndex: fileIndex,
                                                       onlyFile: model.activeFileCount == 1)
                    let firstPage = document.page(at: firstKeptPage(fileStart: pagePos, fileSize: fileSize,
                                                                    skippedPages: model.skippedPages))
                    items.append(PrefixItem(id: fileIndex, proposedName: proposed, page: firstPage))
                }
                pagePos += fileSize
            }
            prefixItems = items
            prefixRoundID += 1
            splitStage = .prefix
        } else {
            // No prefix step — show folder picker now and save directly.
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            panel.title = "Select Output Folder"
            panel.message = "Choose where to save the split PDF files"
            panel.directoryURL = outputDirectory(forSourceFile: model.sourceURL)

            beginPanelSheet(panel) { response in
                guard response == .OK, let folderURL = panel.url else { return }
                let folders = splitPartFolders()
                var names: [String] = []
                for i in 0..<model.fileSizes.count {
                    guard !model.isFileFullySkipped(i) else { continue }
                    names.append(partFolderPath(splitOutputFileName(base: model.baseFileName, separator: filenameSeparator,
                                                                    suffix: model.customFileNames[i] ?? "", fileIndex: i,
                                                                    onlyFile: model.activeFileCount == 1),
                                                folder: folders[i]))
                }
                let plans = model.pdfManager.splitPlans(baseFileName: model.baseFileName,
                                                  customFileNames: model.customFileNames,
                                                  pageToFileMapping: model.pageToFileMapping,
                                                  skippedPages: model.skippedPages,
                                                  separator: filenameSeparator,
                                                  partFolders: folders)
                saveSplitFiles(names: names, plans: plans, into: folderURL, finish: { trashed in
                    sourceWasTrashed = trashed
                    pendingFolderURL = folderURL
                    summaryNames = names
                    splitStage = .summary
                })
            }
        }
    }

    /// Called by PrefixOrderStepView when the user confirms the prefix ordering.
    /// Shows the folder picker, then writes all split files in one pass.
    private func applyPrefixAndSaveSplit(orderedItems: [PrefixItem]) {
        guard saveProgress == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.title = "Select Output Folder"
        panel.message = "Choose where to save the split PDF files"
        panel.directoryURL = outputDirectory(forSourceFile: model.sourceURL)

        beginPanelSheet(panel) { response in
            guard response == .OK, let folderURL = panel.url else { return }
            applyPrefixToFolder(folderURL, orderedItems: orderedItems)
        }
    }

    /// Opens a PDF (the drop zone, Choose PDF…, Finder or the Dock, a drop on the summary).
    /// The model starts the split afresh; this sets the screen back to Step 1 and offers what
    /// the model suggests: Split Double Pages (bookmarks wait until it's answered), or the
    /// double-page hint and then any bookmarks.
    private func openFile(_ url: URL) {
        guard let suggestion = model.load(from: url), let doc = model.document else { return }
        showNewDocument()
        switch suggestion {
        case .splitDoublePages:
            scanSplitRequest = ScanSplitRequest(document: doc, fromLoad: true)
        case .doublePageHint:
            withAnimation { a3HintVisible = true }
            offerBookmarksIfAny()
        case .ordinaryPages:
            offerBookmarksIfAny()
        }
    }

    /// Clear File, Start Over: closes the document and resets the whole flow, whichever
    /// stage it was on.
    private func clearFile() {
        model.clear()
        previewOffset = .zero
        splitStage = .split
        prefixItems = []
        summaryNames = []
        pendingFolderURL = nil
        sourceWasTrashed = false
        bookletRedoNoticeVisible = false
        a3HintVisible = false
        bookmarkOffer = nil
    }

    /// Back to Step 1 for a document whose pages are all new — opened, or just cut by Split
    /// Double Pages — so nothing from an earlier file shows in naming or later.
    private func showNewDocument() {
        isViewFocused = true
        previewOffset = .zero
        suggestBarDismissed = false
        if splitStage != .split { splitStage = .split }
    }

    /// Suggest Splits (#17): reads the pages in a sheet with progress and Cancel, then offers
    /// the parts it found to apply or dismiss. Part names follow Step 2's ensemble. Pages that
    /// still hold two pages side by side are asked about first (#40).
    private func requestSuggestedSplits() {
        guard let doc = model.document, splitSuggestion == nil else { return }
        splitSuggestion = SplitSuggestion(document: doc, ensemble: prefixEnsembleType)
    }

    /// Opens "Split Double Pages" for the current document.
    private func requestScanSplit() {
        guard let doc = model.document else { return }
        scanSplitRequest = ScanSplitRequest(document: doc, fromLoad: false)
    }

    /// Replaces the document with its split pages (`SplitModel.applyScanSplit`), then says
    /// how many pages were skipped and points at Delete and Swap with Next.
    private func applyScanSplit(_ choice: ScanSplitChoice, to source: PDFDocument) {
        guard let split = model.applyScanSplit(choice, to: source) else { return }
        showNewDocument()
        offerBookmarksIfAny()

        let skipped = choice.skippedPages.count
        var notice = try! AttributedString(markdown: "Split into \(split.pageCount) pages")
        if skipped > 0 {
            notice += try! AttributedString(markdown: " — \(skipped) black or empty \(skipped == 1 ? "page is" : "pages are") skipped (press **Delete** on one to keep it)")
        }
        notice += try! AttributedString(markdown: ". Use **Swap with Next** (S) to fix page order if needed.")
        scanSplitNotice = notice
        withAnimation(.easeInOut(duration: 0.2)) { a3SplitNoticeVisible = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            withAnimation(.easeInOut(duration: 0.2)) { a3SplitNoticeVisible = false }
        }
    }

    /// Presents the bookmark sheet when the loaded document has usable bookmarks.
    private func offerBookmarksIfAny() {
        guard model.document != nil, !model.documentBookmarks.isEmpty else { return }
        bookmarkOffer = BookmarkOffer(sections: model.documentBookmarks,
                                      sourceName: model.sourceFileName ?? "")
    }

    /// Builds a `BookletFixRequest` for the current file segment and presents the sheet.
    private func requestBookletFix() {
        guard let doc = model.document,
              let fi = model.pageToFileMapping[model.currentPage] else { return }
        let pages = model.pagesForFile(fi)
        bookletFixRequest = BookletFixRequest(fileIndex: fi, pages: pages, document: doc)
    }

    /// Fix Booklet Order on one file (`SplitModel.applyBookletOrder`). The first time, a
    /// banner points at the per-card icon that repeats the order.
    private func applyBookletOrder(pages: [Int], order: [Int]) {
        guard model.document != nil else { return }
        if model.lastBookletOrder == nil {
            withAnimation(.easeInOut(duration: 0.2)) { bookletRedoNoticeVisible = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                withAnimation(.easeInOut(duration: 0.2)) { bookletRedoNoticeVisible = false }
            }
        }
        model.applyBookletOrder(pages: pages, order: order)
    }

    /// The folder "Sort into folders" puts file `i` in (none when it's off), from its Step 2
    /// part name — or, for a single file kept under its own name, the whole name.
    private func defaultPartFolder(forFile i: Int, mode: PartFolderMode, ensemble: EnsembleType) -> String? {
        let suffix = model.customFileNames[i] ?? ""
        let fileName = splitOutputFileName(base: model.baseFileName, separator: filenameSeparator, suffix: suffix,
                                           fileIndex: i, onlyFile: model.activeFileCount == 1)
        return partFolderName(partName: suffix, fileName: fileName, mode: mode, ensemble: ensemble,
                              numbered: numberedFolders)
    }

    /// Each file's folder when saving straight from Step 2 (no prefix step).
    private func splitPartFolders() -> [Int: String] {
        var folders: [Int: String] = [:]
        for i in 0..<model.fileSizes.count {
            folders[i] = defaultPartFolder(forFile: i, mode: partFolderMode, ensemble: prefixEnsembleType)
        }
        return folders
    }

    private func applyPrefixToFolder(_ folderURL: URL, orderedItems: [PrefixItem]) {
        let sep = UserDefaults.standard.string(forKey: "prefixSeparator") ?? " - "

        // Same numbering and names the user saw in Step 3 (shared with the command line).
        // saveSplitPDF composes "\(base)\(separator)\(suffix).pdf", so with an empty base and
        // separator the suffix is the whole name, minus ".pdf".
        let fullNames = scoreOrderFileNames(forOrderedItems: orderedItems, separator: sep)
        var finalCustomNames: [Int: String] = [:]
        var finalNamesForSummary: [String] = []
        var omittedPages = model.skippedPages   // Step-1 skips, plus any Step-3 skips below
        // The folders as Step 3 showed them, including any the user chose there.
        var folders: [Int: String] = [:]
        for item in orderedItems { folders[item.id] = item.folder }

        for item in orderedItems {
            guard let fullName = fullNames[item.id] else {
                // Skipped in Step 3 → drop this segment's pages so the file isn't written.
                omittedPages.formUnion(model.pagesForFile(item.id))
                continue
            }
            finalCustomNames[item.id] = fullName.hasSuffix(".pdf") ? String(fullName.dropLast(4)) : fullName
            finalNamesForSummary.append(partFolderPath(fullName, folder: folders[item.id]))
        }

        let plans = model.pdfManager.splitPlans(baseFileName: "",
                                          customFileNames: finalCustomNames,
                                          pageToFileMapping: model.pageToFileMapping,
                                          skippedPages: omittedPages,
                                          separator: "",
                                          partFolders: folders)
        saveSplitFiles(names: finalNamesForSummary, plans: plans, into: folderURL, finish: { trashed in
            sourceWasTrashed = trashed
            pendingFolderURL = folderURL   // stored here so summary can offer "Show in Finder"
            summaryNames = finalNamesForSummary
            splitStage = .summary
        })
    }

    /// Saves the split files (`plans`, named `names`) and then moves the original to the Trash
    /// if asked. The writing happens in the background behind a progress sheet
    /// (`writeInBackground`), so a large scan no longer freezes the app.
    ///
    /// When one of `names` lands exactly on the original — same folder, same name, as when a
    /// single part's pages were only cut from A3 — the files are written to a temporary folder
    /// first, so the original has been read in full before anything touches it. Then the
    /// original goes to the Trash (“Move original to Trash”) or, after asking, is replaced, and
    /// the new files move into place. Cancelling there saves nothing and leaves the original
    /// alone. `finish` gets whether the original went to the Trash.
    private func saveSplitFiles(names: [String], plans: [SplitFilePlan], into folder: URL,
                                finish: @escaping (Bool) -> Void) {
        guard saveProgress == nil else { return }
        guard let source = model.sourceURL,
              splitOutputReplacesSource(names: names, folder: folder, source: source) else {
            Task {
                guard let report = await writeInBackground(plans, to: folder) else { return }
                if report.wasCancelled {
                    showNSAlert(title: "Saving Stopped", message: stoppedMessage(report, folder: folder), isError: false)
                    return
                }
                let outcome = PDFManager.splitSaveMessage(report, folder: folder)
                if outcome.isError {
                    showNSAlert(title: outcome.title, message: outcome.message, isError: true)
                    return
                }
                finish(trashSourceFileIfRequested())
            }
            return
        }

        if !deleteSourceAfterSplit {
            guard confirmNSAlert(
                title: "Replace the Original?",
                message: "“\(source.lastPathComponent)” is being saved in the folder it came from, with the same name, so the new version will replace the original.\n\nTo keep the original instead, tick “Move original to Trash” (it stays recoverable there), or give the file a suffix.",
                confirmTitle: "Replace") else { return }
        }

        let fm = FileManager.default
        guard let temp = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                     appropriateFor: folder, create: true) else {
            showNSAlert(title: "Couldn't Save", message: "ScoreSort couldn't make a temporary folder to save into beside \(folder.path).", isError: true)
            return
        }

        Task {
            defer { try? fm.removeItem(at: temp) }
            guard let report = await writeInBackground(plans, to: temp) else { return }
            if report.wasCancelled {
                showNSAlert(title: "Saving Stopped",
                            message: "Nothing was saved, and “\(source.lastPathComponent)” is as it was.",
                            isError: false)
                return
            }
            let outcome = PDFManager.splitSaveMessage(report, folder: folder)
            if outcome.isError {
                showNSAlert(title: outcome.title, message: outcome.message, isError: true)
                return
            }

            var trashed = false
            do {
                if deleteSourceAfterSplit {
                    try fm.trashItem(at: source, resultingItemURL: nil)
                    trashed = true
                }
                for name in names {
                    let from = temp.appendingPathComponent(name)
                    guard fm.fileExists(atPath: from.path) else { continue }
                    let to = folder.appendingPathComponent(name)
                    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: to.path) {
                        _ = try fm.replaceItemAt(to, withItemAt: from)
                    } else {
                        try fm.moveItem(at: from, to: to)
                    }
                }
            } catch {
                showNSAlert(title: "Couldn't Finish Saving",
                            message: "The split files were made, but couldn't be put in \(folder.path): \(error.localizedDescription)" + (trashed ? "\n\nThe original is in the Trash." : ""),
                            isError: true)
                return
            }
            finish(trashed)
        }
    }

    /// Writes `plans` into `folder` on a background thread, behind the progress sheet, from a
    /// copy of the document (`SplitSaveSource`). Nil if the save couldn't start (the user has
    /// been told why).
    private func writeInBackground(_ plans: [SplitFilePlan], to folder: URL) async -> SplitWriteReport? {
        guard let document = model.document else { return nil }
        let progress = SplitSaveProgress(total: plans.count)
        saveProgress = progress
        // Let the sheet appear before the one step that has to run here: a snapshot of a
        // document rebuilt in memory (an untouched one is reopened from its file instead).
        try? await Task.sleep(for: .milliseconds(80))
        guard let source = SplitSaveSource.of(document, loadedFrom: model.sourceURL) else {
            saveProgress = nil
            showNSAlert(title: "Couldn't Save",
                        message: "ScoreSort couldn't put the pages together to save them. Try opening the PDF again.",
                        isError: true)
            return nil
        }
        let report = await progress.run(plans, from: source, expectingPageCount: document.pageCount,
                                        to: folder, stampJob: activeStampJob)
        saveProgress = nil
        return report
    }

    /// What a cancelled save did: how many files were written, where, and which weren't.
    private func stoppedMessage(_ report: SplitWriteReport, folder: URL) -> String {
        let total = report.written.count + report.failures.count + report.notWritten.count
        var message = "Saved \(report.written.count) of \(total) files in \(folder.path)."
        let shown = report.notWritten.prefix(8)
        message += "\n\nNot saved:\n" + shown.joined(separator: "\n")
        if report.notWritten.count > shown.count { message += "\n…and \(report.notWritten.count - shown.count) more" }
        if !report.failures.isEmpty {
            message += "\n\nFailed:\n" + report.failures.map { "\($0.name): \($0.reason)" }.joined(separator: "\n")
        }
        message += "\n\nSave again to finish: files already saved are replaced."
        return message
    }
}

// MARK: - Booklet Order Sheet

/// Sheet shown by "Fix Booklet Order".  Displays candidate reorderings as thumbnail
/// strips with radio buttons, plus a drag-to-reorder custom option as a fallback.
struct BookletOrderSheet: View {
    let request: BookletFixRequest
    /// Total number of files in the document with the same page count (including this one).
    let matchingFileCount: Int
    let onApply: ([Int]) -> Void
    /// Non-nil when there is more than one matching file; applies the order to all of them.
    let onApplyToAll: (([Int]) -> Void)?
    let onCancel: () -> Void

    // -1 means "custom order" is selected; 0…n-1 indexes into `candidates`.
    @State private var selectedOption: Int = 0
    @State private var customOrder: [Int] = []   // local indices within request.pages

    private let candidates: [(label: String, description: String, order: [Int])]

    init(request: BookletFixRequest,
         matchingFileCount: Int,
         onApply: @escaping ([Int]) -> Void,
         onApplyToAll: (([Int]) -> Void)? = nil,
         onCancel: @escaping () -> Void) {
        self.request           = request
        self.matchingFileCount = matchingFileCount
        self.onApply           = onApply
        self.onApplyToAll      = onApplyToAll
        self.onCancel          = onCancel
        self.candidates = bookletCandidates(n: request.pages.count)
        // Custom order starts as the identity permutation.
        _customOrder = State(initialValue: Array(0..<request.pages.count))
    }

    private var n: Int { request.pages.count }

    /// Returns the page at a given local index in the current option's order.
    private func pageForLocalIdx(_ localIdx: Int, option: Int) -> PDFPage? {
        let order: [Int]
        if option == -1 {
            order = customOrder
        } else {
            guard option < candidates.count else { return nil }
            order = candidates[option].order
        }
        guard localIdx < order.count else { return nil }
        let absIdx = request.pages[order[localIdx]]
        return request.document.page(at: absIdx)
    }

    var body: some View {
        VStack(spacing: 0) {
            // ── Header ──────────────────────────────────────────────────────
            VStack(spacing: 4) {
                Text("Fix Booklet Order")
                    .font(.title2).fontWeight(.semibold)
                Text("File \(request.fileIndex + 1) · \(n) pages")
                    .font(.subheadline).foregroundColor(.secondary)
                Text("Choose a reordering that matches how the booklet was scanned, then press Apply.")
                    .font(.caption).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
                    .padding(.top, 2)
            }
            .padding(.top, 28)
            .padding(.bottom, 16)
            .padding(.horizontal, 28)

            Divider()

            // ── Options list ─────────────────────────────────────────────
            // ScrollViewReader lets us programmatically scroll to the custom-order
            // row when the user selects it, avoiding the confusing nested-scroll situation
            // where the inner List absorbs scroll events and hides part of the outer sheet.
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 20) {
                        // Automatic candidate options
                        ForEach(candidates.indices, id: \.self) { optIdx in
                            BookletOptionRow(
                                label: candidates[optIdx].label,
                                description: candidates[optIdx].description,
                                isSelected: selectedOption == optIdx,
                                onSelect: { selectedOption = optIdx }
                            ) {
                                // Thumbnail strip for this candidate
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(0..<n, id: \.self) { localIdx in
                                            BookletThumbnailCell(
                                                page: pageForLocalIdx(localIdx, option: optIdx),
                                                label: "\(localIdx + 1)"
                                            )
                                        }
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 4)
                                }
                            }
                        }

                        // Custom drag-to-reorder option
                        BookletOptionRow(
                            label: "Custom order",
                            description: "Drag rows to set the reading order yourself.",
                            isSelected: selectedOption == -1,
                            onSelect: { selectedOption = -1 }
                        ) {
                            if selectedOption == -1 {
                                // Non-scrolling List: scrollDisabled lets the outer ScrollView
                                // handle all scrolling so the inner list never steals events.
                                // Height is exact — no inner scroll bar, no nested scroll confusion.
                                List {
                                    ForEach(customOrder.indices, id: \.self) { pos in
                                        let localIdx = customOrder[pos]
                                        HStack(spacing: 16) {
                                            Text("\(pos + 1).")
                                                .frame(width: 28, alignment: .trailing)
                                                .foregroundColor(.secondary)
                                                .font(.headline)
                                            BookletThumbnailCell(
                                                page: request.document.page(at: request.pages[localIdx]),
                                                label: "Scan \(localIdx + 1)",
                                                thumbWidth: 180, thumbHeight: 254
                                            )
                                            Text("Page in scan position \(localIdx + 1)")
                                                .font(.subheadline)
                                                .foregroundColor(.secondary)
                                            Spacer()
                                        }
                                        .padding(.vertical, 8)
                                    }
                                    .onMove { from, to in
                                        customOrder.move(fromOffsets: from, toOffset: to)
                                    }
                                }
                                .listStyle(.plain)
                                .scrollDisabled(true)
                                // Each row: 254pt thumb + 20pt label + 16pt vertical padding = ~290pt
                                .frame(height: CGFloat(n) * 290)
                            } else {
                                // Collapsed preview strip when not selected
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(customOrder.indices, id: \.self) { pos in
                                            BookletThumbnailCell(
                                                page: request.document.page(at: request.pages[customOrder[pos]]),
                                                label: "\(pos + 1)"
                                            )
                                        }
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                        .id("customRow")
                    }
                    .padding(24)
                }
                .onChange(of: selectedOption) { _, newVal in
                    if newVal == -1 {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo("customRow", anchor: .top)
                        }
                    }
                }
            }

            Divider()

            // ── Footer buttons ───────────────────────────────────────────
            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if let applyAll = onApplyToAll {
                    Button("Apply to All (\(matchingFileCount) files)") {
                        let order = selectedOption == -1 ? customOrder : candidates[selectedOption].order
                        applyAll(order)
                    }
                    .disabled(selectedOption >= candidates.count && selectedOption != -1)
                    .help("Apply this reordering to all \(matchingFileCount) files with \(request.pages.count) pages")
                }
                Button("Apply") {
                    let order = selectedOption == -1 ? customOrder : candidates[selectedOption].order
                    onApply(order)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedOption >= candidates.count && selectedOption != -1)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
        .frame(minWidth: 580, minHeight: 500)
    }
}

/// A single radio-button row inside `BookletOrderSheet`.
private struct BookletOptionRow<Content: View>: View {
    let label: String
    let description: String
    let isSelected: Bool
    let onSelect: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: isSelected ? "circle.inset.filled" : "circle")
                        .foregroundColor(isSelected ? .accentColor : .secondary)
                        .font(.system(size: 16))
                        .padding(.top, 1)
                        .accessibilityHidden(true)   // the button's text names it; selection is a trait below
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).fontWeight(.medium)
                        Text(description)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            content()
                .padding(.leading, 26)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected
                      ? Color.accentColor.opacity(0.07)
                      : Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? Color.accentColor.opacity(0.4) : Color.secondary.opacity(0.15),
                        lineWidth: isSelected ? 1.5 : 1)
        )
    }
}

/// A single thumbnail cell used in the booklet-order sheet.
/// Default size ~90×127 pt for horizontal strips; pass larger values for the
/// drag-to-reorder list where each row shows one page at full readability.
private struct BookletThumbnailCell: View {
    let page: PDFPage?
    let label: String
    var thumbWidth: CGFloat  = 90
    var thumbHeight: CGFloat = 127

    var body: some View {
        VStack(spacing: 4) {
            PDFPageView(page: page, rotation: 0)
                .frame(width: thumbWidth, height: thumbHeight)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Split Pattern
/// The stride and what can be done with it, on one line, over how it works.
struct SplitPatternBox: View {
    @ObservedObject var model: SplitModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Split Pattern")
                .font(.headline)

            HStack(spacing: 8) {
                Text("Stride:")
                    .foregroundColor(.secondary)
                Stepper(value: $model.stride, in: 1...20, label: {
                    Text("\(model.stride) \(model.stride == 1 ? "page" : "pages")")
                        .frame(minWidth: 55, alignment: .leading)
                })
                .fixedSize()
                .help("Pages per file. Press 1–9 to set it from the keyboard")

                Button("Apply to All") { model.applyStride() }
                    .help("Split the whole PDF by this stride, clearing any manual adjustments")

                Button("From Here (R)") { model.restrideFromCurrentPage() }
                    .disabled(model.currentPage == 0 || model.currentPage >= model.totalPages - 1)
                    .help("Re-stride: apply this stride from the current page to the end, keeping all earlier splits intact")

                Spacer(minLength: 0)

                // Here rather than in the toolbar: it belongs with Apply to All, which also
                // sets every split at once.
                Button("Clear All") { model.clearAllSplits() }
                    .disabled(model.splitMarkers.isEmpty)
                    .help("Remove every split and start the pattern again")
            }
            .buttonStyle(.bordered)
            .lineLimit(1)

            VStack(alignment: .leading, spacing: 4) {
                Text("**Stride** is the number of pages per output file. Press **1–9** to set it, then **Apply to All** to place split markers every N pages automatically.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("Then navigate with ← → and press **Space** to fine-tune. Pressing Space in the *middle* of a file adds a split there. Pressing Space at the *start* of a file (highlighted in orange) removes that split and merges the file with the one above.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("If the parts change length (e.g. a 3-page piccolo part in a 4-page set), go to where the next part *should* start, press its number of pages, then **From Here** (**R**) to apply that stride from there to the end, keeping all earlier splits intact.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(NSColor.controlBackgroundColor))
        )
    }
}

// MARK: - Output Files List
/// Step 1's list of the files the split will make. It scrolls to keep the file you're on in
/// view as you move through the pages.
struct SplitOutputFilesList: View {
    @ObservedObject var model: SplitModel
    let onFixBookletOrder: (BookletFixRequest) -> Void
    /// Applies the last booklet order to these pages.
    let onRepeatBookletOrder: (_ pages: [Int], _ order: [Int]) -> Void
    /// A card was clicked. Step 1 takes the keyboard back for the page navigator: clicking a
    /// card used to leave it wherever it landed, so ← → stopped paging until you clicked the
    /// preview.
    let onUse: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    // Built once per redraw, not once per card.
                    let mapping = model.pageToFileMapping
                    ForEach(0..<model.numberOfFiles, id: \.self) { fileIndex in
                        card(fileIndex, mapping: mapping).id(fileIndex)
                    }
                }
            }
            .onAppear { showCurrentFile(in: proxy) }
            .onChange(of: model.currentPage) { showCurrentFile(in: proxy) }
            .onChange(of: model.currentFileIndex) { showCurrentFile(in: proxy) }
        }
    }

    /// Scrolls just far enough to show the current page's file; one already in view stays put,
    /// so clicking a card never moves it. Waits for the update, as a split just added has no
    /// card to scroll to yet. Not animated: with the arrow held down, each step measured from a
    /// list still moving and it stopped short of the file.
    private func showCurrentFile(in proxy: ScrollViewProxy) {
        afterViewUpdate {
            if let file = model.currentFileIndex { proxy.scrollTo(file) }
        }
    }

    private func card(_ fileIndex: Int, mapping: [Int: Int]) -> some View {
        let pageCount = fileIndex < model.fileSizes.count ? model.fileSizes[fileIndex] : 0
        let canFix = pageCount >= 4 && pageCount % 4 == 0
        let canRepeat = canFix && model.lastBookletOrder?.n == pageCount
        let fix: (() -> Void)? = canFix ? {
            guard let doc = model.document else { return }
            onFixBookletOrder(BookletFixRequest(fileIndex: fileIndex, pages: model.pagesForFile(fileIndex), document: doc))
        } : nil
        let repeatLast: (() -> Void)? = canRepeat ? {
            guard let last = model.lastBookletOrder else { return }
            onRepeatBookletOrder(model.pagesForFile(fileIndex), last.order)
        } : nil
        return FilePreviewCard(
            fileIndex: fileIndex,
            pageToFileMapping: mapping,
            totalPages: model.totalPages,
            baseFileName: model.baseFileName,
            customFileNames: model.customFileNames,
            currentPage: model.currentPage,
            isFullySkipped: model.isFileFullySkipped(fileIndex),
            isPartiallySkipped: model.isFilePartiallySkipped(fileIndex),
            skippedPages: model.skippedPages,
            isSelected: model.selectedFileIndices.contains(fileIndex),
            onNavigate: { pageIndex in
                model.currentPage = pageIndex
                onUse()
            },
            onSelect: { isCmd, isShift in
                model.selectFile(fileIndex, command: isCmd, shift: isShift)
                onUse()
            },
            onFixBookletOrder: fix,
            onRedoBookletOrder: repeatLast
        )
    }
}

// MARK: - Split Controls Section
struct SplitControlsSection: View {
    @Binding var currentPage: Int
    let splitMarkers: Set<Int>
    let fileSizes: [Int]
    let totalPages: Int
    let skippedPages: Set<Int>
    @Binding var skipMode: SkipMode
    let onToggleMarker: () -> Void
    let onSkipCurrentFile: () -> Void
    let onSkipCurrentPage: () -> Void

    /// Returns which file index the current page belongs to, and the size of that file.
    private var currentFileInfo: (fileIndex: Int, fileStart: Int, fileSize: Int)? {
        var pos = 0
        for (i, size) in fileSizes.enumerated() {
            if currentPage >= pos && currentPage < pos + size {
                return (i, pos, size)
            }
            pos += size
        }
        return nil
    }

    /// True if the current page is in skippedPages.
    private var currentPageIsSkipped: Bool { skippedPages.contains(currentPage) }

    /// True if every page in the current file is skipped.
    private var currentFileIsFullySkipped: Bool {
        guard let info = currentFileInfo else { return false }
        let pages = info.fileStart..<(info.fileStart + info.fileSize)
        return pages.allSatisfy { skippedPages.contains($0) }
    }

    /// Label for the skip/unskip button, derived from skip mode and current state.
    private var skipButtonLabel: String {
        switch skipMode {
        case .page:
            return currentPageIsSkipped ? "Un-skip Page" : "Skip Page"
        case .file:
            return currentFileIsFullySkipped ? "Un-skip File" : "Skip File"
        }
    }

    private var skipButtonIcon: String {
        switch skipMode {
        case .page:
            return currentPageIsSkipped ? "arrow.uturn.backward" : "trash"
        case .file:
            return currentFileIsFullySkipped ? "arrow.uturn.backward" : "trash"
        }
    }

    private var skipButtonIsActive: Bool {
        skipMode == .page ? currentPageIsSkipped : currentFileIsFullySkipped
    }

    var body: some View {
        VStack(spacing: 10) {
            // ── Row 1: Navigation ──────────────────────────────────────────
            HStack {
                Button(action: firstPage) {
                    Image(systemName: "chevron.backward.to.line").accessibilityLabel("First page")
                }
                .disabled(currentPage == 0)

                Button(action: previousPage) {
                    Image(systemName: "chevron.left").accessibilityLabel("Previous page")
                }
                .disabled(currentPage == 0)

                Spacer()

                VStack(spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Page \(currentPage + 1) of \(totalPages)")
                            .font(.headline)
                        if currentPageIsSkipped {
                            Text("SKIPPED")
                                .font(.caption2)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.15))
                                .foregroundColor(.red)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    // Show which output file this page belongs to
                    if let info = currentFileInfo {
                        let isAtStart = currentPage == info.fileStart
                        let endPage = info.fileStart + info.fileSize - 1
                        let rangeText = info.fileStart == endPage
                            ? "p.\(info.fileStart + 1)"
                            : "pp.\(info.fileStart + 1)–\(endPage + 1)"
                        let skipSuffix = currentFileIsFullySkipped ? " — skipped" : ""
                        Text("File \(info.fileIndex + 1) (\(rangeText), \(info.fileSize) \(info.fileSize == 1 ? "page" : "pages"))\(isAtStart && currentPage > 0 ? " — split marker" : "")\(skipSuffix)")
                            .font(.caption)
                            .foregroundColor(currentFileIsFullySkipped ? .red
                                            : (isAtStart && currentPage > 0) ? .orange
                                            : .secondary)
                    }
                }

                Spacer()

                Button(action: nextPage) {
                    Image(systemName: "chevron.right").accessibilityLabel("Next page")
                }
                .disabled(currentPage >= totalPages - 1)

                Button(action: lastPage) {
                    Image(systemName: "chevron.forward.to.line").accessibilityLabel("Last page")
                }
                .disabled(currentPage >= totalPages - 1)
            }
            .padding(.horizontal)

            Divider()
                .padding(.horizontal)

            // ── Row 2: Split marker (left) · skip toggle + Skip button (right) ──
            // The toggle is a modifier for the skip button, so they travel together as one
            // unit. Swap with Next (S) is in the Fix Scan menu: it's a page-order repair.
            HStack(spacing: 12) {
                Button(action: onToggleMarker) {
                    if splitMarkers.contains(currentPage) {
                        Label("Remove Split (Space)", systemImage: "xmark.circle")
                    } else {
                        Label("Add Split Here (Space)", systemImage: "scissors")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(currentPage == 0)
                .lineLimit(1)

                Spacer()

                // Skip group: mode toggle immediately left of the action button
                HStack(spacing: 10) {
                    VStack(spacing: 2) {
                        Text("Skip")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        HStack(spacing: 4) {
                            Text("Page")
                                .font(.caption)
                                .foregroundColor(skipMode == .page ? .primary : .secondary)
                            // Hidden, but VoiceOver reads it.
                            Toggle("Skip the whole file, not just this page", isOn: Binding(
                                get: { skipMode == .file },
                                set: { skipMode = $0 ? .file : .page }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.mini)
                            .help("Controls whether Delete / the Skip button targets just this page or the whole output file")
                            Text("File")
                                .font(.caption)
                                .foregroundColor(skipMode == .file ? .primary : .secondary)
                        }
                    }
                    .fixedSize()

                    Button(action: {
                        switch skipMode {
                        case .page: onSkipCurrentPage()
                        case .file: onSkipCurrentFile()
                        }
                    }) {
                        Label(skipButtonLabel, systemImage: skipButtonIcon)
                            .foregroundColor(skipButtonIsActive ? .orange : .red)
                    }
                    .buttonStyle(.bordered)
                    .lineLimit(1)
                    .help(skipMode == .page
                          ? (currentPageIsSkipped ? "Un-skip this page (Delete)" : "Skip this page (Delete)")
                          : (currentFileIsFullySkipped ? "Un-skip this output file (Delete)" : "Skip this output file (Delete)"))
                }
            }
            .padding(.horizontal)
        }
        .padding(.vertical)
    }

    private func firstPage() { currentPage = 0 }
    private func lastPage()  { currentPage = totalPages - 1 }

    private func previousPage() {
        if currentPage > 0 { currentPage -= 1 }
    }

    private func nextPage() {
        if currentPage < totalPages - 1 { currentPage += 1 }
    }
}
