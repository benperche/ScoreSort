//
//  ScoreSortApp.swift
//  ScoreSort
//
//  The app: the window and its five tabs (Combine, Rename, Split, Rotate, Stamp), app-wide
//  state, the menu bar, Sparkle updates and the app delegate. Each tab lives in its own folder,
//  shared views in Shared/, the Settings panes in Settings/, and the logic in Logic/. The
//  command line starts in CLI/Entry.swift, which is the real @main.
//

import SwiftUI
import os
@preconcurrency import PDFKit
import UniformTypeIdentifiers
import Combine
import Sparkle

// MARK: - App State
class AppState: ObservableObject {
    @Published var selectedTab = 0 {
        didSet { DiagnosticLog.shared.currentArea = Self.areaName(forTab: selectedTab) }
    }
    /// Help ▸ Report a Problem's report, while its sheet is open.
    @Published var problemReport: ProblemReport?

    /// What Report a Problem calls a tab.
    static func areaName(forTab tab: Int) -> String {
        switch AppTab(rawValue: tab) {
        case .combine: return "Combine PDFs"
        case .rename:  return "Rename Files"
        case .split:   return "Split PDF"
        case .rotate:  return "Rotate Pages"
        case .stamp:   return "Stamp"
        case nil:      return "ScoreSort"
        }
    }

    /// Opens Report a Problem with this session's notes.
    /// After a crash, offers its report as ScoreSort opens (#42). Not in tests, and not while
    /// another sheet is up (it's offered next time instead: nothing is marked as seen).
    @MainActor func offerCrashReportIfAny() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              problemReport == nil, openChoice == nil else { return }
        let defaults = UserDefaults.standard
        let since = defaults.object(forKey: crashReportsCheckedKey) as? Date
        defaults.set(Date(), forKey: crashReportsCheckedKey)
        guard let found = crashReportToOffer(since: since, folders: crashReportFolders) else { return }
        commandLog.notice("offering the report of a crash at \(found.report.date, privacy: .public), \(found.earlier, privacy: .public) earlier")
        problemReport = .crash(found.report, earlier: found.earlier)
    }

    @MainActor func showProblemReport() {
        problemReport = ProblemReport.current(tab: Self.areaName(forTab: selectedTab),
                                              paper: PaperSize.current.name,
                                              entries: DiagnosticLog.shared.all)
    }
    @Published var showingKeyboardHelp = false
    @Published var showingWelcomeTour = false
    let combineMenuState = CombineMenuState()
    /// Formats the selection in the Stamp tab's text editor. App-level so the Format menu
    /// (⌘B / ⌘I) can reach it; inert whenever no stamp editor is on screen.
    let stampFormatter = StampTextFormatter()
    /// Bridges the *active* tab's actions to the File/Edit/View/⟨tab⟩ menus.
    let tabCommands = TabCommands()

    // MARK: Files opened from outside (Open With, the Dock icon) — #21

    /// Files on their way to a tab: the tab named takes them (`takePendingOpen` in each tab)
    /// and clears this.
    @Published var pendingOpen: PendingOpen?
    /// A single file that could go to several tabs, waiting for the user to pick one.
    @Published var openChoice: OpenChoice?

    /// Sends files opened from Finder or the Dock to the right tab (`routeOpenedFiles`), or
    /// asks where a single file should go.
    func handleOpenedFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        showingWelcomeTour = false
        showingKeyboardHelp = false
        let current = AppTab(rawValue: selectedTab) ?? .combine
        switch routeOpenedFiles(urls, current: current, currentTabHasContent: tabCommands.slice.clear != nil) {
        case .open(let tab, let items):
            deliver(items, to: tab)
        case .choose(let url, let tabs):
            openChoice = OpenChoice(url: url, options: tabs)
        case .unsupported:
            showNSAlert(title: "Can\u{2019}t Open That Here",
                        message: "ScoreSort opens PDFs, images (JPEG, PNG, TIFF, HEIC, BMP, GIF) and folders of them.",
                        isError: true)
        }
    }

    /// Switches to `tab` and hands it `urls`.
    func deliver(_ urls: [URL], to tab: AppTab) {
        selectedTab = tab.rawValue
        pendingOpen = PendingOpen(tab: tab, urls: urls)
    }

    /// The files for `tab`, if any are waiting — taken, so they're loaded once.
    func takePendingOpen(for tab: AppTab) -> [URL]? {
        guard let open = pendingOpen, open.tab == tab else { return nil }
        pendingOpen = nil
        return open.urls
    }
}

struct PendingOpen: Identifiable, Equatable {
    let id = UUID()
    let tab: AppTab
    let urls: [URL]
}

struct OpenChoice: Identifiable {
    let id = UUID()
    let url: URL
    let options: [AppTab]
}

/// Files the system asked ScoreSort to open (`AppDelegate.application(_:open:)`). They can
/// arrive before the window exists — opening a file is often what launches the app — so
/// they wait here until `ContentView` is on screen to take them.
@MainActor
final class ExternalOpenQueue: ObservableObject {
    static let shared = ExternalOpenQueue()
    @Published private(set) var pending: [URL] = []

    func receive(_ urls: [URL]) { pending += urls }

    func take() -> [URL] {
        defer { pending = [] }
        return pending
    }
}

// MARK: - Tab Commands (menu bridge for the active tab)
// The active tab publishes a TabSlice describing the contextual verbs and its own
// action list; the menu command structs read it. Only the active tab writes (each
// tab guards its publish on `selectedTab == myTab`), so the slice always reflects
// whatever tab is on screen. Standard-editing keys (⌘A/⌘Z/⌫) and bare keys are NOT
// bound here — they stay in each tab's onKeyPress/NSEvent handlers; the menu rows
// for them are clickable only. See CLAUDE.md on CommandMenu shortcut interception.

/// One row in the adaptive ⟨active-tab⟩ menu.
struct MenuAction: Identifiable {
    let id = UUID()
    let title: String
    /// A *modifier* shortcut only (nil for none). Never a bare key / standard-editing key.
    var key: KeyEquivalent? = nil
    var modifiers: EventModifiers = .command
    var isEnabled: Bool = true
    let perform: () -> Void
}

/// The active tab's contextual menu commands. Closures are nil when unavailable
/// (the corresponding menu item is then disabled). Editing-ish verbs (Select All,
/// Delete/Skip) live in `tabActions` rather than the Edit menu, so the system Edit menu
/// (text Undo/Cut/Copy/Paste/Select All) is left untouched, except for `undo`.
struct TabSlice {
    var openTitle: String = "Open\u{2026}"        // File ▸ ⌘O
    var open: (() -> Void)? = nil
    var primaryTitle: String = "Save"             // File ▸ ⌘S (context: Create PDF / Save Split / …)
    var primarySave: (() -> Void)? = nil
    var openInPreview: (() -> Void)? = nil        // File ▸ ⇧⌘P (Combine)
    var print: (() -> Void)? = nil                // File ▸ ⌘P (Combine)
    var clearTitle: String = "Clear"              // File ▸ ⌘⌫ label (e.g. "Start Over" on done screens)
    var clear: (() -> Void)? = nil                // File ▸ ⌘⌫
    var togglePresets: (() -> Void)? = nil        // View ▸ ⌥⌘P (Combine)
    var tabActions: [MenuAction] = []             // the adaptive "Actions" menu
    /// Edit ▸ Undo / Redo for a tab with its own undo history (Split's Step 1). Nil leaves
    /// macOS's own items, which text fields and Combine's `UndoManager` use.
    var undo: TabUndo? = nil
}

/// A tab's own undo history for the Edit menu. A nil closure greys its item out.
struct TabUndo {
    var undo: (() -> Void)?
    var redo: (() -> Void)?
}

final class TabCommands: ObservableObject {
    @Published var slice = TabSlice()
}

/// Reveals a file (selected in its parent folder) or opens a folder in Finder. No-op on nil.
func revealInFinder(_ url: URL?) {
    guard let url = url else { return }
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
        NSWorkspace.shared.open(url)
    } else {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Combine Menu State
// Shared object observed by CombinerCommands. Updated from CombineView via
// .onChange/.onAppear (after body completes) to avoid mid-update publishing.
class CombineMenuState: ObservableObject {
    @Published var canRemove   = false
    @Published var canMoveUp   = false
    @Published var canMoveDown = false
    @Published var canGroup    = false
    @Published var hasFiles    = false
    @Published var isPanelOpen = false  // disables menu shortcuts while a file panel is open
    @Published var isActiveTab = false  // disables the Combiner menu's bare-key shortcuts
                                        // (↑ ↓ ⌫ c p) when another tab is on screen

    var removeSelected:          () -> Void = {}
    var moveUp:                  () -> Void = {}
    var moveDown:                () -> Void = {}
    var selectAll:               () -> Void = {}
    var group:                   () -> Void = {}
    var selectPrevious:          () -> Void = {}
    var selectNext:              () -> Void = {}
    var selectPreviousExtending: () -> Void = {}
    var selectNextExtending:     () -> Void = {}
    var togglePresetSidebar:     () -> Void = {}
}

// MARK: - File Commands (contextual Open / Save / Preview / Clear for the active tab)
/// The text being typed in when a menu item was chosen from the keyboard, nil if it was
/// clicked or nothing is being typed. A menu shortcut takes its keys from text fields, so
/// ⌘⌫ would otherwise clear the whole job from the middle of naming a part.
func textEditedByShortcut(event: NSEvent?, responder: NSResponder?) -> NSTextView? {
    guard event?.type == .keyDown, let text = responder as? NSTextView, text.isEditable else { return nil }
    return text
}

struct FileCommands: Commands {
    @ObservedObject var appState: AppState
    @ObservedObject var commands: TabCommands

    var body: some Commands {
        // Open… replaces File ▸ New.
        CommandGroup(replacing: .newItem) {
            Button(commands.slice.openTitle) { commands.slice.open?() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(commands.slice.open == nil)
        }
        // Save / export, preview, clear replace the Save slot.
        CommandGroup(replacing: .saveItem) {
            Button(commands.slice.primaryTitle) { commands.slice.primarySave?() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(commands.slice.primarySave == nil)

            Button("Open in Preview") { commands.slice.openInPreview?() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(commands.slice.openInPreview == nil)

            Divider()

            Button(commands.slice.clearTitle) {
                // Typing a name, ⌘⌫ deletes back to the start of the line, as in any Mac app.
                if let text = textEditedByShortcut(event: NSApp.currentEvent, responder: NSApp.keyWindow?.firstResponder) {
                    text.deleteToBeginningOfLine(nil)
                } else {
                    commands.slice.clear?()
                }
            }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(commands.slice.clear == nil)
        }
        // ⌘P is free (⇧⌘P is Open in Preview, ⌥⌘P toggles the presets sidebar) and is a
        // modifier shortcut, so binding it in the menu bar is safe under the rule that only
        // non-editing shortcuts live here.
        // SwiftUI gave this WindowGroup no Close item — checked against the running app, where
        // neither File nor Window had one, so ⌘W did nothing. Closing quits, via
        // applicationShouldTerminateAfterLastWindowClosed.
        CommandGroup(after: .saveItem) {
            Button("Close") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: .command)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print\u{2026}") { commands.slice.print?() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(commands.slice.print == nil)
        }
    }
}

// MARK: - Undo Commands (Edit ▸ Undo / Redo for a tab with its own history)
/// Replaces macOS's Undo and Redo only while a tab supplies its own. A menu shortcut takes
/// ⌘Z from text fields even when its item is greyed out, so a tab must supply `undo` only
/// while its own window has the keyboard (`WindowKeyObserver`) and no field is on screen.
struct UndoCommands: Commands {
    @ObservedObject var commands: TabCommands

    var body: some Commands {
        if let history = commands.slice.undo {
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { history.undo?() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(history.undo == nil)
                Button("Redo") { history.redo?() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(history.redo == nil)
            }
        }
    }
}

// MARK: - View Commands (tab switching + panel toggles)
struct ViewCommands: Commands {
    @ObservedObject var appState: AppState

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Combine PDFs") { appState.selectedTab = 0 }
                .keyboardShortcut("1", modifiers: .command)
            Button("Rename Files") { appState.selectedTab = 1 }
                .keyboardShortcut("2", modifiers: .command)
            Button("Split PDF") { appState.selectedTab = 2 }
                .keyboardShortcut("3", modifiers: .command)
            Button("Rotate Pages") { appState.selectedTab = 3 }
                .keyboardShortcut("4", modifiers: .command)
            Button("Stamp") { appState.selectedTab = 4 }
                .keyboardShortcut("5", modifiers: .command)

            Divider()

            Button("Show/Hide Presets") { appState.tabCommands.slice.togglePresets?() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(appState.tabCommands.slice.togglePresets == nil)

            #if DEBUG
            Divider()

            // Screenshot helper: the tour and README images are 2560 × 1600, i.e. a
            // 1280 × 800 window on a Retina display. `.defaultSize` can't do this — it
            // only applies before macOS has a remembered frame — so this sets it outright.
            // Debug-only: it's a maintainer tool, not something users need.
            Button("Set Window to 1280 × 800 (screenshots)") {
                guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
                var frame = window.frame
                // Keep the top edge put so the window doesn't wander up the screen.
                frame.origin.y += frame.height - 800
                frame.size = NSSize(width: 1280, height: 800)
                window.setFrame(frame, display: true)
            }
            #endif
        }
    }
}

// MARK: - Tab Actions Commands (the adaptive "Actions" menu for the current tab)
// A single stable-titled menu whose *contents* are the active tab's actions
// (SwiftUI can't reliably retitle a CommandMenu, so the title stays "Actions").
struct TabActionsCommands: Commands {
    @ObservedObject var commands: TabCommands

    var body: some Commands {
        CommandMenu("Actions") {
            ForEach(commands.slice.tabActions) { action in
                let button = Button(action.title) { action.perform() }
                    .disabled(!action.isEnabled)
                if let key = action.key {
                    button.keyboardShortcut(key, modifiers: action.modifiers)
                } else {
                    button
                }
            }
        }
    }
}

// MARK: - Format Commands (text styling in the Stamp tab's editor)
// ⌘B / ⌘I are safe to bind here even though they're editing keys: nothing else in the app
// uses them, and the formatter is inert unless a stamp text view exists, so they can't
// steal a keystroke from another field.
struct FormatCommands: Commands {
    @ObservedObject var formatter: StampTextFormatter

    var body: some Commands {
        CommandMenu("Format") {
            Button("Bold") { formatter.toggleBold() }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!formatter.isAvailable)
            Button("Italic") { formatter.toggleItalic() }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(!formatter.isAvailable)
        }
    }
}

// MARK: - Help Commands
struct HelpCommands: Commands {
    @ObservedObject var appState: AppState

    var body: some Commands {
        // Replace the default "AppName Help" item (which shows a "no help" error)
        // with our own entries.
        CommandGroup(replacing: .help) {
            Button("Welcome Tour\u{2026}") {
                appState.showingWelcomeTour = true
            }
            .keyboardShortcut("/", modifiers: .command)

            Button("Keyboard Shortcuts\u{2026}") {
                appState.showingKeyboardHelp = true
            }
            .keyboardShortcut("`", modifiers: .command)

            Divider()
            OpenAIAssistantsSettingsButton()

            Divider()
            Button("Report a Problem\u{2026}") {
                appState.showProblemReport()
            }
        }
    }
}

// MARK: - Sparkle Updater (direct distribution via website / GitHub releases)
// Drives auto-update checks against the appcast at Info.plist's SUFeedURL.
final class UpdaterViewModel: ObservableObject {
    private let updaterController: SPUStandardUpdaterController
    private var updaterStarted = false
    @Published var canCheckForUpdates = false
    init() {
        // Don't show Sparkle's "check for updates automatically?" permission prompt on
        // the very first launch — it greets brand-new users before they've used the app.
        // We defer *starting* the updater (which is what triggers the scheduled check and
        // the prompt) until the second launch. Manual "Check for Updates…" still works on
        // first launch via checkForUpdates(), which starts the updater on demand.
        let defaults = UserDefaults.standard
        let launchCount = defaults.integer(forKey: "appLaunchCount") + 1
        defaults.set(launchCount, forKey: "appLaunchCount")
        let startNow = launchCount >= 2

        // Pass startingUpdater: false so we control exactly when it starts.
        updaterController = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        updaterController.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        if startNow { startUpdaterIfNeeded() }
    }

    private func startUpdaterIfNeeded() {
        guard !updaterStarted else { return }
        updaterStarted = true
        updaterController.startUpdater()
    }

    func checkForUpdates() {
        // A user-initiated check is never the unwanted first-launch prompt, so it's fine
        // to start the updater here if it hasn't been started yet.
        startUpdaterIfNeeded()
        updaterController.updater.checkForUpdates()
    }
}

// MARK: - Main App
// Started by `ScoreSortEntry` (CLI/Entry.swift), which first checks for a command-line verb.
struct ScoreSortApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState()
    @StateObject private var renamerManager = RenamerManager()
    @StateObject private var presetStore = EnsemblePresetStore()
    @StateObject private var stampStore = StampStore()
    @StateObject private var updaterViewModel = UpdaterViewModel()

    init() {
        // Before `RenamerManager` is created (a StateObject is made when the body is first
        // built): it copies the band order. From applicationDidFinishLaunching this ran too
        // late, so after every launch Rename and Settings had the built-in band order, and
        // Save in Settings would have written that over the person's own.
        InstrumentOrders.setup()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .environmentObject(renamerManager)
                .environmentObject(presetStore)
                .environmentObject(stampStore)
        }
        // Default window size on first launch. Users can resize freely and the size is
        // then remembered. (Temporarily set to 1280×800 when taking screenshots.)
        .defaultSize(width: 940, height: 800)

        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About ScoreSort") {
                    // Standard macOS About panel (icon + name + version from Info.plist).
                    // Avoids a custom Window scene, which would add an entry to the Window menu.
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel(options: [.credits: aboutPanelCredits()])
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates\u{2026}") { updaterViewModel.checkForUpdates() }
                    .disabled(!updaterViewModel.canCheckForUpdates)
            }
            FileCommands(appState: appState, commands: appState.tabCommands)
            UndoCommands(commands: appState.tabCommands)
            ViewCommands(appState: appState)
            TabActionsCommands(commands: appState.tabCommands)
            FormatCommands(formatter: appState.stampFormatter)
            HelpCommands(appState: appState)
        }

        Settings {
            AppPreferencesView()
                .environmentObject(renamerManager)
                .environmentObject(presetStore)
                .environmentObject(stampStore)
        }
    }
}

/// Credits shown in the standard About panel: the date this build was last updated
/// (from the executable's modification date, so it tracks each release automatically —
/// Ben ships frequently, so a date reads more meaningfully than the version alone) plus
/// authorship. Falls back to just the authorship line if the date can't be read.
func aboutPanelCredits() -> NSAttributedString {
    let author = "Developed by Ben Perche and Claude"
    var text = author
    if let path = Bundle.main.executableURL?.path,
       let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date {
        let df = DateFormatter()
        df.dateStyle = .long
        df.timeStyle = .none
        text = "Updated \(df.string(from: date))\n\(author)"
    }
    text += "\n\nFree software under the GNU General Public License, version 3.\n"
        + "Source code: github.com/benperche/ScoreSort"
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    para.paragraphSpacing = 6
    let credits = NSMutableAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: 11),
        .foregroundColor: NSColor.secondaryLabelColor,
        .paragraphStyle: para
    ])
    // Sparkle's MIT/BSD notices must ship with the app: `Acknowledgements.txt` is a bundle
    // resource, and its text is shown in full below the credits (the panel scrolls).
    if let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt"),
       let notices = try? String(contentsOf: url, encoding: .utf8) {
        let left = NSMutableParagraphStyle()
        left.alignment = .left
        credits.append(NSAttributedString(string: "\n\n" + notices, attributes: [
            .font: NSFont.systemFont(ofSize: 9),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: left
        ]))
    }
    return credits
}

// MARK: - App Delegate
class AppDelegate: NSObject, NSApplicationDelegate {
    // Set true once the main window has appeared. Until then we must NOT quit on
    // last-window-close: at launch Sparkle's update dialog can appear before the
    // SwiftUI WindowGroup window is on screen (the window is created async), and
    // dismissing Sparkle's dialog would otherwise look like "last window closed"
    // and terminate the app before the main window ever shows.
    static var mainWindowHasAppeared = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return AppDelegate.mainWindowHasAppeared
    }

    /// Finder's Open With, or files and folders dropped on the Dock icon (#21). Queued for
    /// `ContentView`, which may not exist yet if this is what launched the app.
    func application(_ application: NSApplication, open urls: [URL]) {
        ExternalOpenQueue.shared.receive(urls)
    }
}

// MARK: - Main Content View
struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("hasSeenWelcomeTour") private var hasSeenWelcomeTour = false

    var body: some View {
        ZStack {
            TabView(selection: Binding(
                get: { appState.selectedTab },
                set: { newValue in DispatchQueue.main.async { appState.selectedTab = newValue } }
            )) {
                CombineView(showingKeyboardHelp: $appState.showingKeyboardHelp,
                            menuState: appState.combineMenuState)
                    .tabItem {
                        Label("Combine PDFs", systemImage: "doc.on.doc")
                    }
                    .tag(0)

                RenamerView()
                    .tabItem {
                        Label("Rename Files", systemImage: "folder.badge.gearshape")
                    }
                    .tag(1)

                SplitView()
                    .tabItem {
                        Label("Split PDF", systemImage: "scissors")
                    }
                    .tag(2)

                RotateView()
                    .tabItem {
                        Label("Rotate Pages", systemImage: "rotate.right")
                    }
                    .tag(3)

                StampView()
                    .tabItem {
                        Label("Stamp", systemImage: "seal")
                    }
                    .tag(4)
            }
            // Raised from 900 for the Stamp tab: its fixed-width designer column plus the
            // preview and the two output choices below don't fit any narrower.
            .frame(minWidth: 1020, minHeight: 700)
            .onAppear {
                // Now that the main window is on screen, allow quit-on-last-window-close.
                AppDelegate.mainWindowHasAppeared = true
                if !hasSeenWelcomeTour {
                    hasSeenWelcomeTour = true
                    // Short delay lets the window finish rendering before the overlay appears
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        appState.showingWelcomeTour = true
                    }
                }
                // A crash last time: offer its report (#42), once the window has settled and
                // any file opened from Finder has been taken. On the very first launch this
                // only starts the clock.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    appState.offerCrashReportIfAny()
                }
            }
            // A saved file that couldn't be read, or a save that failed (SavedFileNoticeBanner.swift).
            .savedFileNotices()
            // Files opened from Finder or the Dock (#21) arrive at AppDelegate.application(_:open:)
            // and are taken here once the window is on screen. This window is preferred for
            // them, so SwiftUI doesn't open another window each time; with nothing on screen
            // (opening a file is what launched the app) it still makes this one.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .onReceive(ExternalOpenQueue.shared.$pending) { urls in
                guard !urls.isEmpty else { return }
                DispatchQueue.main.async { appState.handleOpenedFiles(ExternalOpenQueue.shared.take()) }
            }
            .sheet(item: $appState.problemReport) { report in
                ReportProblemView(report: report) { appState.problemReport = nil }
            }
            .sheet(item: $appState.openChoice) { choice in
                OpenChoiceView(choice: choice) { tab in
                    appState.openChoice = nil
                    if let tab { appState.deliver([choice.url], to: tab) }
                }
            }

            // Welcome tour overlay — shown on first launch and from Help menu
            if appState.showingWelcomeTour {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { appState.showingWelcomeTour = false }
                    .transition(.opacity)

                WelcomeTourView(onDismiss: { appState.showingWelcomeTour = false })
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .center)))

                Button("") { appState.showingWelcomeTour = false }
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
            }

            // Keyboard shortcuts overlay — tap the backdrop or press Escape/⏎ to close
            if appState.showingKeyboardHelp {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .onTapGesture { appState.showingKeyboardHelp = false }
                    .transition(.opacity)

                ShortcutsHelpView(onDismiss: { appState.showingKeyboardHelp = false })
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .center)))

                // Invisible button so Escape dismisses the overlay
                Button("") { appState.showingKeyboardHelp = false }
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: appState.showingKeyboardHelp)
        .animation(.easeInOut(duration: 0.2), value: appState.showingWelcomeTour)
    }
}

// MARK: - Open In… (a single file opened from outside, #21)

/// Asks which tab a single opened file should go to.
struct OpenChoiceView: View {
    let choice: OpenChoice
    /// The tab picked, or nil for Cancel.
    let onPick: (AppTab?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open \u{201C}\(choice.url.lastPathComponent)\u{201D} in\u{2026}")
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
            VStack(spacing: 8) {
                ForEach(choice.options) { tab in
                    Button { onPick(tab) } label: {
                        Text(tab.openTitle).frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .keyboardShortcut(tab == choice.options.first ? .defaultAction : nil)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { onPick(nil) }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
