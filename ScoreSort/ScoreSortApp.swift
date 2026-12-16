//
//  ScoreSortApp.swift
//  ScoreSort
//
//  A macOS app for managing music PDFs:
//  - Renaming sheet music files with sequential prefixes
//  - Splitting PDFs into separate files
//  - Rotating odd or even pages in PDF files
//

import SwiftUI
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
/// Undo, Delete/Skip) live in `tabActions` rather than the Edit menu, so the system
/// Edit menu (text Undo/Cut/Copy/Paste/Select All) is left untouched.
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

            Button(commands.slice.clearTitle) { commands.slice.clear?() }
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        InstrumentOrders.setup()
    }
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

// MARK: - Keyboard Shortcuts Help
struct ShortcutsHelpView: View {
    var onDismiss: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Keyboard Shortcuts")
                    .font(.title2)
                    .fontWeight(.semibold)

                shortcutSection("Global (View & File menus)") {
                    shortcutRow("⌘1 – ⌘5", "Switch tab (Combine / Rename / Split / Rotate / Stamp)")
                    shortcutRow("⌘O", "Open — add files / choose a PDF or folder")
                    shortcutRow("⌘S", "Primary action — Create PDF / Save / Rename (per tab)")
                    shortcutRow("⇧⌘F", "Show in Finder (the folder we’re working from)")
                    shortcutRow("⌘⌫", "Clear / Start Over")
                    shortcutRow("⌘,", "Preferences")
                    shortcutRow("⌘/", "Welcome tour")
                    shortcutRow("⌘`", "This shortcuts panel")
                }

                shortcutSection("Combine PDFs") {
                    shortcutRow("↑ / ↓", "Select previous / next file")
                    shortcutRow("⇧↑ / ⇧↓", "Extend selection up / down")
                    shortcutRow("⌘A", "Select all files")
                    shortcutRow("⌫", "Remove selected files")
                    shortcutRow("⌘↑ / ⌘↓", "Move selected files up / down")
                    shortcutRow("C", "Collate selected files into a group")
                    shortcutRow("⌘Z / ⇧⌘Z", "Undo / Redo")
                    shortcutRow("⌥⌘P", "Show / hide the presets panel (also P)")
                    shortcutRow("⇧⌘P", "Open the combined PDF in Preview")
                    shortcutRow("⌘P", "Print the combined PDF")
                    shortcutRow("Space", "Quick Look the selected file")
                    shortcutRow("⌘T", "Booklet page turns (in Booklet output)")
                }

                shortcutSection("Rename Files") {
                    shortcutRow("⌫", "Move selected files to “Don’t Rename”")
                    shortcutRow("⌘R", "Rescan the current folder")
                }

                shortcutSection("Split PDF") {
                    shortcutRow("← / →", "Previous / next page")
                    shortcutRow("⌘← / ⌘→", "First / last page")
                    shortcutRow("↑ / ↓", "Jump between output files")
                    shortcutRow("⇧↑ / ⇧↓", "Extend the output-file selection")
                    shortcutRow("Space", "Add / remove a split at the current page")
                    shortcutRow("S", "Swap the current page with the next")
                    shortcutRow("R", "Re-stride: apply stride from here to the end")
                    shortcutRow("⌫", "Skip the current page / output file")
                    shortcutRow("⌘Z / ⇧⌘Z", "Undo / Redo split edits")
                    shortcutRow("↩", "Next step (Name Files)")
                    shortcutRow("⎋", "Back to the previous step")
                }

                shortcutSection("Rotate Pages") {
                    shortcutRow("← / →", "Previous / next page")
                    shortcutRow("⌘← / ⌘→", "First / last page")
                    shortcutRow(", / .", "Rotate current page left / right")
                }

                shortcutSection("Stamp") {
                    shortcutRow("⌘O", "Add PDFs or a folder to stamp")
                    shortcutRow("⌘S", "Stamp the added files")
                    shortcutRow("⌘⌫", "Clear the file list")
                    shortcutRow("← / →", "Previous / next page")
                    shortcutRow("⌘← / ⌘→", "First / last page of the whole queue")
                    shortcutRow("↑ / ↓", "Previous / next file")
                    shortcutRow("⌘B / ⌘I", "Bold / italic the selected stamp text")
                    shortcutRow("⌘N", "New stamp")
                    shortcutRow("⌘D", "Duplicate this stamp")
                    shortcutRow("⇧⌘F", "Show the previewed file in Finder")
                }


                HStack {
                    Spacer()
                    Button("Done") { onDismiss() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
                .padding(.top, 4)
            }
            .padding(36)
        }
        .frame(width: 500)
        .frame(maxHeight: 620)
        .background(Color(NSColor.windowBackgroundColor))
        .cornerRadius(12)
        .shadow(color: .black.opacity(0.25), radius: 20, x: 0, y: 8)
    }

    private func shortcutSection(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundColor(.primary)
            content()
        }
    }

    private func shortcutRow(_ shortcut: String, _ description: String) -> some View {
        HStack {
            Text(shortcut)
                .font(.system(.body, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(description)
        }
        .padding(.leading, 8)
    }
}

// MARK: - Welcome Tour

/// Data model for a single page of the welcome tour.
struct WelcomeTourPage {
    /// SF Symbols name for the header icon.
    let icon: String
    /// Accent colour for the icon.
    let iconColor: Color
    /// Keyboard shortcut badge shown top-right (e.g. "⌘1"), nil for the welcome page.
    let tabShortcut: String?
    /// Card title.
    let title: String
    /// One-line italicised use-case description shown below the title, nil for page 1.
    let useCase: String?
    /// Body paragraphs — each string supports inline Markdown (**bold**, `code`, *italic*).
    let bodyParagraphs: [String]
    /// Tip callout text (supports inline Markdown). Pass nil for no callout.
    let tipText: String?
    /// Asset-catalog image or GIF name to display at the top of the card.
    /// Leave nil until screenshots are ready — an SF Symbols illustration is shown instead.
    let imageName: String?

    static let all: [WelcomeTourPage] = [

        // ── Page 1: Welcome ───────────────────────────────────────────────
        WelcomeTourPage(
            icon: "music.note.list",
            iconColor: .accentColor,
            tabShortcut: nil,
            title: "Welcome to ScoreSort",
            useCase: nil,
            bodyParagraphs: [
                "This app contains a suite of tools for music librarians, music educators, publishers and copyists for working with scanned or digital music PDFs.",
                "Each tab handles a different stage of a typical workflow, arranged in order from most commonly used to least common — this short tour gives you a quick overview of each one.",
                "The app is designed to work closely with the macOS Finder. Usually the easiest way to get files into the app will be by dragging files or folders onto the relevant page of this app.",
                "You can return to this tour at any time via **Help → Welcome Tour**."
            ],
            tipText: "If your files live in Google Drive or Dropbox, install the desktop app so your folders appear in Finder.",
            imageName: nil
        ),

        // ── Page 2: Combine PDFs ──────────────────────────────────────────
        WelcomeTourPage(
            icon: "doc.on.doc",
            iconColor: .blue,
            tabShortcut: "⌘1",
            title: "Combine PDFs",
            useCase: "You have separate PDF files — one per instrument part — and want to merge them into a single document, ready to print all in one go.",
            bodyParagraphs: [
                "Drag your files (or a whole folder) into the app, then reorder with **⌘↑ / ⌘↓** or by dragging. You can also drag in **images** (JPEG, PNG, TIFF…) — each becomes a page of your paper size (A4 or Letter, set in Settings ▸ Combiner) — and insert a blank sheet anywhere with **Add Blank Page**. Set how many copies of each part you need with the stepper beside it.",
                "You can save your usual instrument allocations as **Ensemble Presets** in Preferences. These can be viewed in the Presets sidebar to help you remember the normal number of parts required. Use **Apply to Files** to attempt to automatically match your preset allocations to your filenames.",
                "When ready, click **Create PDF** to save the combined file, **Print…** to send it straight to the printer, or **Open in Preview** to check it first without saving a new document. The combined PDF creates a clickable **table of contents** (one bookmark per file), shown in Preview's sidebar.",
                "**Advanced: Booklets:** You can switch the output menu at the bottom left from *Single pages* to **Booklet** to let the app automatically impose the files onto the page as a booklet, ready to be folded. For example, you can have it print two pages onto an A3 (or tabloid) sheet, or 4 pages double sided. **Double size** prints two A4 pages onto A3 paper (or two Letter pages onto Tabloid), **Fit A4 landscape** (or Letter) prints into an A5 (or half-letter) booklet. The first time you choose Booklet, ScoreSort explains how to set your printer up for two-sided printing.",
                "Published music rarely matches A4 or Letter exactly, so booklet mode has a **Scale** box beside the output menu: 100% fits each page to its half of the sheet, higher fills more of it, lower leaves more space around the music. It applies to Create PDF and Preview as well as printing, so a booklet you save is already the right size.",
                "**Advanced: Collate Sets:** Select a group of parts and press **C** to interleave their pages in the output document. Ideal where you have a number of parts required for multiple players, for example in a percussion section — each player's copies will print together in a ready-to-distribute stack."
            ],
            tipText: "⌫ removes selected files · ⌘Z undoes any change · ⌘↑ / ⌘↓ reorders",
            imageName: "tour-combiner"
        ),

        // ── Page 3: Rename Files ──────────────────────────────────────────
        WelcomeTourPage(
            icon: "folder.badge.gearshape",
            iconColor: .orange,
            tabShortcut: "⌘2",
            title: "Rename Files",
            useCase: "You have a folder of parts with unhelpful filenames (e.g. `scan001.pdf`) and want to rename them consistently.",
            bodyParagraphs: [
                "Drag a folder onto the **right side** to replace the filenames of multiple files at once — for example for parts downloaded from IMSLP. A preview window shows the top of each file so you can identify each part.",
                "Enter a base name (e.g. `Beethoven Symphony 5`), then fill in each instrument name. The app intelligently suggests instrument names and numbers as you type — accept suggestions with the arrow keys and Return.",
                "Once all names are filled in, toggle **Prefix score order** to step through the score-order flow, or skip straight to saving files to a chosen folder."
            ],
            tipText: "Tab moves between instrument name fields · You can change the default score order in Preferences",
            imageName: "tour-renamer"
        ),

        // ── Page 4: Score Order Sorter ────────────────────────────────────
        WelcomeTourPage(
            icon: "list.number",
            iconColor: .orange,
            tabShortcut: "⌘2",
            title: "Score Order Sorter",
            useCase: "You have a folder of already-named parts and want to add score-order prefix numbers so they sort correctly in Finder.",
            bodyParagraphs: [
                "Drag a folder onto the **left side** of the Rename Files tab. The app detects instrument names and assigns sequential prefix numbers automatically (e.g. `01 - Beethoven - Flute.pdf`).",
                "Files whose instrument name isn't recognised appear at the top, highlighted in orange — double-click any of them to assign a number manually.",
                "Adjust the order as needed using the up/down arrows, then click **Rename Files** to apply."
            ],
            tipText: "Switch between Wind Band, Jazz Band, and Orchestra orderings to match your ensemble",
            imageName: "tour-score-order"
        ),

        // ── Page 5: Split PDF ─────────────────────────────────────────────
        WelcomeTourPage(
            icon: "scissors",
            iconColor: .green,
            tabShortcut: "⌘3",
            title: "Split PDF",
            useCase: "You have one large PDF — e.g. a complete scan of all parts bound together — and need to split it into separate instrument files.",
            bodyParagraphs: [
                "Drop the PDF and use **← →** to move through pages. Press **Space** to toggle a split marker, and **↑ ↓** to jump to the first page of each output file. Equally-spaced markers can be placed automatically using the **stride** control. Once you have entered your split markers, you can also choose to skip certain sections of the PDF in the output using your **Delete** key.",
                "In Step 2, name each output file — the same flow as Rename Files. Toggle **Prefix score order** to add score-order numbers automatically in Step 3.",
                "**Two-page & booklet scans:** Drop a scan with two pages side by side — A3 or tabloid sheets, or a book scanner's mix of spreads and single pages — and ScoreSort offers to cut each one into separate pages, finding the gap between the pages and setting aside black or empty ones. If a booklet was scanned out of reading order, put each booklet in its own split, then use **Fix Booklet Order** to restore the page order automatically — or **Swap with Next (S)** to nudge individual pages."
            ],
            tipText: "Space toggles a split marker · S swaps a page with the next · Delete skips a page or file · ⌘← / ⌘→ jumps to first / last page",
            imageName: "tour-splitter"
        ),

        // ── Page 6: Rotate Pages ──────────────────────────────────────────
        WelcomeTourPage(
            icon: "rotate.right",
            iconColor: .purple,
            tabShortcut: "⌘4",
            title: "Rotate Pages",
            useCase: "Your scan has multiple pages that came out sideways or upside-down and need correcting before use.",
            bodyParagraphs: [
                "Drop a PDF and use **← →** to navigate pages. Rotate the current page, all pages, or all odd / even pages — handy for landscape-scanned scores where every other page is upside-down.",
                "Save the corrected PDF when you're done."
            ],
            tipText: "← → navigates pages · rotating odd/even pages is useful for two-sided landscape scans",
            imageName: "tour-rotator"
        ),

        // ── Page 7: Stamp ─────────────────────────────────────────────────
        // No screenshot yet — imageName is optional, so this reads as a text page until
        // "tour-stamp" is added to the asset catalog.
        WelcomeTourPage(
            icon: "seal",
            iconColor: .pink,
            tabShortcut: "⌘5",
            title: "Stamp",
            useCase: "Your parts need marking as your ensemble's — \"Property of Example School Band\" — the way you'd use a rubber stamp.",
            bodyParagraphs: [
                "Design a stamp: set the text, font, size and colour, bold or italic **just the words you choose**, and put it anywhere on the page by clicking one of the nine positions or dragging it on the preview. Save as many as you need — one per school or ensemble.",
                "Add PDFs or images here to stamp files you already have, or switch stamping on from the **Stamp** button in the Combine and Split tabs to mark their output as it's written.",
                "Type **{date}** or **{year}** in the text for a copy date. Stamps are burned into the page, so they print everywhere and can't be deleted out of the PDF."
            ],
            tipText: "A Combine preset can carry its ensemble's stamp, so applying the preset arms the right one",
            // The image slot is live but the asset doesn't exist yet: the view guards with
            // `if let nsImage = NSImage(named:)`, so this reads as a text page until
            // Scripts/capture-screenshots.py adds tour-stamp.
            imageName: "tour-stamp"
        ),
    ]
}

// MARK: - Welcome Tour View

/// Reports the natural height of the current tour page so the card can hug its content.
private struct TourContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct WelcomeTourView: View {
    var onDismiss: () -> Void

    @State private var currentPage = 0
    @State private var goingForward = true
    @State private var contentHeight: CGFloat = 0

    private let pages = WelcomeTourPage.all
    /// The card hugs each page's content up to this height, then scrolls — so a short
    /// page (like the welcome page) isn't stretched to the full window height.
    private let maxContentHeight: CGFloat = 600

    var body: some View {
        VStack(spacing: 0) {

            // ── Content: card hugs the page's height, scrolling past the cap ──
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    TourPageContentView(page: pages[currentPage])
                        .id(currentPage)
                        .transition(.asymmetric(
                            insertion: .move(edge: goingForward ? .trailing : .leading)
                                        .combined(with: .opacity),
                            removal:   .move(edge: goingForward ? .leading : .trailing)
                                        .combined(with: .opacity)
                        ))
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: TourContentHeightKey.self,
                                                   value: geo.size.height)
                        })
                }
                .frame(height: min(max(contentHeight, 1), maxContentHeight))
                .onPreferenceChange(TourContentHeightKey.self) { contentHeight = $0 }
                .onChange(of: currentPage) { _, newValue in
                    proxy.scrollTo(newValue, anchor: .top)   // reset to top on each page change
                }
                .animation(.easeInOut(duration: 0.25), value: contentHeight)
            }

            Divider()

            // ── Navigation bar ────────────────────────────────────────────
            HStack(alignment: .center) {

                // Back button
                Button {
                    goingForward = false
                    withAnimation(.easeInOut(duration: 0.25)) { currentPage -= 1 }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                }
                .buttonStyle(.plain)
                .foregroundColor(currentPage == 0 ? .clear : .accentColor)
                .disabled(currentPage == 0)

                Spacer()

                // Page-dot indicators
                HStack(spacing: 8) {
                    ForEach(pages.indices, id: \.self) { i in
                        Circle()
                            .fill(currentPage == i
                                  ? Color.accentColor
                                  : Color.secondary.opacity(0.3))
                            .frame(width: 7, height: 7)
                            .scaleEffect(currentPage == i ? 1.25 : 1.0)
                            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: currentPage)
                            .onTapGesture {
                                goingForward = i > currentPage
                                withAnimation(.easeInOut(duration: 0.25)) { currentPage = i }
                            }
                    }
                }

                Spacer()

                // Next / Get Started button
                if currentPage < pages.count - 1 {
                    Button {
                        goingForward = true
                        withAnimation(.easeInOut(duration: 0.25)) { currentPage += 1 }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Next")
                            Image(systemName: "chevron.right")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Get Started") { onDismiss() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
        .frame(width: 700)
        .background(Color(NSColor.windowBackgroundColor))
        .cornerRadius(14)
        .shadow(color: .black.opacity(0.28), radius: 24, x: 0, y: 10)
    }
}

// MARK: - Tour Page Content View

struct TourPageContentView: View {
    let page: WelcomeTourPage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // ── Screenshot — full image, no cropping ──────────────────────
            if let name = page.imageName, let nsImage = NSImage(named: name) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay(
                        Rectangle()
                            .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 0.5)
                    )
            }

            // ── Text content ──────────────────────────────────────────────
            VStack(alignment: .leading, spacing: 0) {

                // Header row
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: page.icon)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(page.iconColor)

                    Text(page.title)
                        .font(.headline)

                    Spacer()

                    if let shortcut = page.tabShortcut {
                        Text(shortcut)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.12))
                            .cornerRadius(4)
                    }
                }
                .padding(.top, page.imageName != nil ? 14 : 28)

                if let useCase = page.useCase {
                    Text(useCase)
                        .font(.callout)
                        .italic()
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 5)
                }

                Divider()
                    .padding(.vertical, 10)

                // Body paragraphs
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(page.bodyParagraphs.indices, id: \.self) { i in
                        Text(markdownString: page.bodyParagraphs[i])
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .lineSpacing(1.5)
                    }
                }

                // Tip callout
                if let tip = page.tipText {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lightbulb.fill")
                            .foregroundColor(.yellow)
                            .font(.footnote)
                            .padding(.top, 1)
                        Text(markdownString: tip)
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(Color.yellow.opacity(0.25), lineWidth: 1)
                    )
                    .cornerRadius(7)
                    .padding(.top, 12)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
        }
    }
}

// MARK: - Tour Image View (supports PNG and animated GIF)

/// Wraps NSImageView so both static screenshots and animated GIFs display correctly.
/// Slot is ready — just add the image to the asset catalog and set `imageName` on the page.
struct TourImageView: NSViewRepresentable {
    let imageName: String

    func makeNSView(context: Context) -> NSImageView {
        let iv = NSImageView()
        iv.animates = true   // enables GIF animation automatically
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.image = NSImage(named: imageName)
        return iv
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        nsView.image = NSImage(named: imageName)
    }
}

// MARK: - Markdown Text helper

extension View {
    /// Renders a String containing inline Markdown (**bold**, *italic*, `code`) as a SwiftUI Text.
    func markdownText(_ string: String) -> Text {
        if let attr = try? AttributedString(
            markdown: string,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attr)
        }
        return Text(string)
    }
}

extension Text {
    /// Initialises a Text view that renders inline Markdown in the string.
    init(markdownString string: String) {
        if let attr = try? AttributedString(
            markdown: string,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            self.init(attr)
        } else {
            self.init(string)
        }
    }
}

// MARK: - Preferences View
struct PreferencesView: View {
    @Binding var ensembleType: EnsembleType
    @Binding var instrumentOrder: [String]
    /// Separator between the numeric prefix and filename in the Score Order Sorter,
    /// e.g. " - " → "01 - Flute.pdf".
    @Binding var prefixSeparator: String

    @State private var editableOrder: [String]
    @State private var newInstrument: String = ""
    @Environment(\.dismiss) private var dismiss
    @AppStorage("filenameSeparator") private var filenameSeparator: String = " - "
    @AppStorage(PartFolderMode.defaultsKey) private var partFolderDefault: PartFolderMode = .off
    @AppStorage(PartFolderMode.numberedDefaultsKey) private var numberedFolders: Bool = false

    private var partFolderSettingDescription: String {
        let what: String
        switch partFolderDefault {
        case .off:
            what = "Parts are saved and renamed side by side, as usual."
        case .section:
            what = "Each part goes into a folder for its section: Woodwind, Brass, Percussion and Strings, with a concert band's piano, string bass and other rhythm parts in Brass. An orchestra adds a Rhythm folder (piano, guitar); a jazz band has Saxophones, Trumpets, Trombones and Rhythm."
        case .instrument:
            what = "Each part goes into a folder for its instrument: Flute, Clarinet, Alto Saxophone… (Clarinet 1, 2 and 3 share one)."
        }
        return what + " Handy for giving each group of players just their own folder. The score, and any part ScoreSort doesn't recognise, stay at the top. The Splitter and Renamer also have this “Sort into folders” menu beside their save and rename buttons; changing it there changes it here too, and it stays as you last left it."
    }

    init(ensembleType: Binding<EnsembleType>, instrumentOrder: Binding<[String]>, prefixSeparator: Binding<String>) {
        self._ensembleType = ensembleType
        self._instrumentOrder = instrumentOrder
        self._prefixSeparator = prefixSeparator
        self._editableOrder = State(initialValue: instrumentOrder.wrappedValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            // ── Scrollable content ────────────────────────────────────────────
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {

                    Text("Instrument Order Preferences")
                        .font(.title2)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, alignment: .center)

                    // ── Ensemble type selector ────────────────────────────────
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Ensemble Type:")
                            .font(.headline)
                        // Deferred: this binding reaches RenamerManager.ensembleType, whose
                        // didSet republishes the instrument order and can start a folder rescan.
                        Picker("Ensemble Type", selection: $ensembleType.deferredCommit()) {
                            Text("Wind Band").tag(EnsembleType.band)
                            Text("Jazz Band").tag(EnsembleType.jazz)
                            Text("Orchestra").tag(EnsembleType.orchestra)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: ensembleType) { _, newType in
                            editableOrder = InstrumentOrders.getOrder(for: newType)
                        }
                    }

                    Divider()

                    // ── Instrument list ───────────────────────────────────────
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Instruments (in order):")
                                .font(.headline)
                            Spacer()
                            Button("Reset to Default") {
                                // The built-in order (not the saved one); Save to keep it.
                                editableOrder = InstrumentOrders.defaultOrder(for: ensembleType)
                            }
                            .font(.caption)
                        }

                        Text("Files are numbered sequentially based on this order. Drag to reorder.")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        List {
                            ForEach(Array(editableOrder.enumerated()), id: \.element) { index, instrument in
                                HStack(spacing: 8) {
                                    VStack(spacing: 2) {
                                        Button(action: {
                                            if index > 0 { editableOrder.swapAt(index, index - 1) }
                                        }) {
                                            Image(systemName: "chevron.up").font(.caption).accessibilityLabel("Move \(instrument) up")
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(index == 0)

                                        Button(action: {
                                            if index < editableOrder.count - 1 {
                                                editableOrder.swapAt(index, index + 1)
                                            }
                                        }) {
                                            Image(systemName: "chevron.down").font(.caption).accessibilityLabel("Move \(instrument) down")
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(index == editableOrder.count - 1)
                                    }
                                    .padding(.leading, 4)

                                    Text("\(index + 1).")
                                        .foregroundColor(.secondary)
                                        .frame(width: 36, alignment: .trailing)

                                    Text(instrument)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    Button(action: { editableOrder.remove(at: index) }) {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundColor(.red)
                                            .accessibilityLabel("Remove \(instrument)")
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.trailing, 4)
                                }
                            }
                            .onMove { source, destination in
                                editableOrder.move(fromOffsets: source, toOffset: destination)
                            }
                        }
                        .listStyle(.bordered)
                        .frame(height: 300)

                        // Add new instrument
                        HStack {
                            TextField("Add new instrument...", text: $newInstrument)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addInstrument() }
                            Button(action: addInstrument) {
                                Image(systemName: "plus.circle.fill").accessibilityLabel("Add instrument")
                            }
                            .disabled(newInstrument.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }

                    Divider()

                    // ── Suffix separator (Splitter & Bulk Rename) ─────────────
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Suffix Separator:")
                            .font(.headline)
                        HStack(spacing: 10) {
                            TextField("e.g.  - ", text: $filenameSeparator)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                                .font(.system(.body, design: .monospaced))
                            Text("Inserted between base name and suffix, e.g.  Beethoven\(filenameSeparator)Flute.pdf")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Reset") { filenameSeparator = " - " }
                                .font(.caption)
                        }
                        Text("Leave blank to join base name and suffix with no separator. Used by both the Splitter and Bulk Part Rename.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // ── Prefix separator (Score Order Sorter) ─────────────────
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Prefix Separator:")
                            .font(.headline)
                        HStack(spacing: 10) {
                            TextField("e.g.  - ", text: $prefixSeparator)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                                .font(.system(.body, design: .monospaced))
                            Text("Inserted between the number prefix and filename, e.g.  01\(prefixSeparator)Flute.pdf")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Reset") { prefixSeparator = " - " }
                                .font(.caption)
                        }
                        Text("Leave blank to join number and filename with no separator. Used by the Score Order Sorter.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // ── Folder search depth ───────────────────────────────────
                    VStack(alignment: .leading, spacing: 6) {
                        @AppStorage("renamerSearchRecursively") var searchRecursively: Bool = false
                        Toggle("Search subfolders recursively", isOn: $searchRecursively)
                            .toggleStyle(.checkbox)
                        Text("When off (default), only PDFs directly inside the dropped folder are shown. When on, PDFs inside any nested subfolders are included too.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Divider()

                    // ── Sort into folders (Splitter, Score Order Sorter, Bulk Rename) ──
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Sort parts into folders:", selection: $partFolderDefault) {
                            ForEach(PartFolderMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                        .font(.headline)
                        Text(partFolderSettingDescription)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Toggle("Number section folders (1 Woodwind, 2 Brass, 3 Percussion…)", isOn: $numberedFolders)
                            .toggleStyle(.checkbox)
                            .padding(.top, 4)
                        Text("So the folders list in score order in Finder, not alphabetically. Each section always has the same number, even when a piece has no parts for some sections.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(28)
            }

            // ── Sticky footer ─────────────────────────────────────────────────
            Divider()
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    // Saved to instrument-orders.json for this ensemble, so it lasts beyond
                    // quitting; it used to live only in memory.
                    if let problem = InstrumentOrders.saveOrder(editableOrder, for: ensembleType) {
                        showNSAlert(title: "Couldn\u{2019}t Save the Instrument Order", message: problem, isError: true)
                    }
                    instrumentOrder = editableOrder
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
    }
    
    private func addInstrument() {
        let trimmed = newInstrument.trimmingCharacters(in: .whitespaces).lowercased()
        if !trimmed.isEmpty && !editableOrder.contains(trimmed) {
            editableOrder.append(trimmed)
            newInstrument = ""
        }
    }
}

// MARK: - App Preferences View (Settings scene root — two tabs)
struct AppPreferencesView: View {
    @EnvironmentObject var renamerManager: RenamerManager
    @EnvironmentObject var presetStore: EnsemblePresetStore
    /// Persisted so callers can request a specific tab before opening the window.
    @AppStorage("preferredPrefsTab") private var preferredPrefsTab: String = "combiner"
    @State private var selectedTab: String = "combiner"

    var body: some View {
        TabView(selection: $selectedTab) {
            CombinerPreferencesView()
                .tabItem { Label("Combiner", systemImage: "doc.on.doc") }
                .tag("combiner")

            PreferencesView(
                ensembleType: $renamerManager.ensembleType,
                instrumentOrder: $renamerManager.customInstrumentOrder,
                prefixSeparator: $renamerManager.prefixSeparator
            )
            .tabItem { Label("Renamer", systemImage: "folder.badge.gearshape") }
            .tag("renamer")

            AIAssistantsPreferencesView()
                .tabItem { Label("AI Assistants", systemImage: "sparkles") }
                .tag("ai")
        }
        .frame(width: 680, height: 720)
        .onAppear { selectedTab = preferredPrefsTab }
        // Fires even when the window is already open, so deep-linking works
        // whether the window is freshly opened or already visible.
        .onChange(of: preferredPrefsTab) { _, newTab in selectedTab = newTab }
    }
}

// MARK: - Paper size (Combiner pane)

/// Settings ▸ Combiner ▸ Paper size: Automatic (the default printer's paper, or the region's),
/// A4 or Letter. Used only where there's no page to follow (`Logic/PaperSize.swift`).
struct PaperSizeSettingRow: View {
    @AppStorage(PaperSizeChoice.defaultsKey) private var choice: PaperSizeChoice = .automatic

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Picker("Paper size:", selection: $choice) {
                Text("Automatic (\(PaperSize.system.name))").tag(PaperSizeChoice.automatic)
                Text("A4").tag(PaperSizeChoice.a4)
                Text("US Letter").tag(PaperSizeChoice.letter)
            }
            .fixedSize()
            Text("For pictures, blank pages, booklets fitted onto one sheet and the two-sided test sheet. PDFs keep their own page size.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Combiner Preferences View
struct CombinerPreferencesView: View {
    @EnvironmentObject var presetStore: EnsemblePresetStore
    @State private var selectedId: UUID?
    @State private var editingPreset: EnsemblePreset?
    @State private var newPartName: String = ""
    @State private var showingAddPreset = false
    @State private var showingDeleteConfirm = false

    var body: some View {
        HSplitView {
            // Left panel: preset list
            VStack(spacing: 0) {
                List(selection: $selectedId) {
                    ForEach(presetStore.presets) { preset in
                        Text(preset.name)
                            .tag(preset.id)
                            .contextMenu {
                                Button("Duplicate") {
                                    presetStore.duplicatePreset(preset.id)
                                    selectedId = presetStore.selectedPresetId
                                    editingPreset = presetStore.selectedPreset
                                }
                                Divider()
                                Button("Delete…", role: .destructive) {
                                    selectedId = preset.id
                                    showingDeleteConfirm = true
                                }
                            }
                    }
                    .onMove { from, to in
                        presetStore.movePresets(from: from, to: to)
                    }
                }
                .listStyle(.bordered)

                Divider()

                HStack(spacing: 0) {
                    Button { showingAddPreset = true } label: {
                        Image(systemName: "plus")
                            .frame(width: 28, height: 24)
                            .accessibilityLabel("New preset")
                    }
                    .buttonStyle(.plain)

                    Button {
                        // Fall back to first preset if selection was lost
                        if selectedId == nil { selectedId = presetStore.presets.first?.id }
                        if selectedId != nil { showingDeleteConfirm = true }
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 28, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(presetStore.presets.isEmpty)

                    Divider()
                        .frame(height: 16)
                        .padding(.horizontal, 2)

                    // Up / Down reorder buttons
                    Button {
                        guard let id = selectedId,
                              let idx = presetStore.presets.firstIndex(where: { $0.id == id }),
                              idx > 0 else { return }
                        presetStore.movePresets(from: [idx], to: idx - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled({
                        guard let id = selectedId,
                              let idx = presetStore.presets.firstIndex(where: { $0.id == id })
                        else { return true }
                        return idx == 0
                    }())

                    Button {
                        guard let id = selectedId,
                              let idx = presetStore.presets.firstIndex(where: { $0.id == id }),
                              idx < presetStore.presets.count - 1 else { return }
                        presetStore.movePresets(from: [idx], to: idx + 2)
                    } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled({
                        guard let id = selectedId,
                              let idx = presetStore.presets.firstIndex(where: { $0.id == id })
                        else { return true }
                        return idx == presetStore.presets.count - 1
                    }())

                    Spacer()

                    Divider()
                        .frame(height: 16)
                        .padding(.horizontal, 2)

                    Menu {
                        Button("Export All Presets…") {
                            let csv = presetStore.exportCSV()
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = "ScoreSort Presets.csv"
                            panel.allowedContentTypes = [.commaSeparatedText]
                            if panel.runModal() == .OK, let url = panel.url {
                                try? csv.write(to: url, atomically: true, encoding: .utf8)
                            }
                        }
                        Button("Import Presets from CSV…") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.commaSeparatedText]
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url,
                               let csv = try? String(contentsOf: url, encoding: .utf8) {
                                presetStore.importCSV(csv)
                                selectedId = presetStore.presets.last?.id
                                editingPreset = presetStore.presets.last
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 24)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            }
            .frame(minWidth: 160, idealWidth: 180, maxWidth: 220)

            // Right panel: edit selected preset
            if editingPreset != nil {
                VStack(alignment: .leading, spacing: 0) {
                    // Name
                    HStack {
                        Text("Name:")
                            .fontWeight(.medium)
                        TextField("Preset name", text: Binding(
                            get: { editingPreset?.name ?? "" },
                            set: { editingPreset?.name = $0; saveEditing() }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 6)

                    PresetStampPicker(stampId: Binding(
                        get: { editingPreset?.stampId },
                        set: { editingPreset?.stampId = $0; saveEditing() }
                    ))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)

                    Divider()

                    Text("Parts:")
                        .fontWeight(.medium)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 4)

                    List {
                        ForEach(editingPreset?.parts ?? [], id: \.id) { part in
                            let idx = editingPreset?.parts.firstIndex(where: { $0.id == part.id }) ?? 0
                            let count = editingPreset?.parts.count ?? 0
                            PresetPartRow(
                                part: Binding(
                                    get: {
                                        editingPreset?.parts.first { $0.id == part.id } ?? part
                                    },
                                    set: { newVal in
                                        if let i = editingPreset?.parts.firstIndex(where: { $0.id == part.id }) {
                                            editingPreset?.parts[i] = newVal
                                        }
                                    }
                                ),
                                onMarkDirty: { saveEditing() },
                                onDelete: {
                                    editingPreset?.parts.removeAll { $0.id == part.id }
                                    if let updated = editingPreset?.parts {
                                        editingPreset?.parts = renumberAfterDeletion(updated)
                                    }
                                    saveEditing()
                                },
                                onMoveUp: idx > 0 ? {
                                    editingPreset?.parts.move(fromOffsets: IndexSet(integer: idx), toOffset: idx - 1)
                                    saveEditing()
                                } : nil,
                                onMoveDown: idx < count - 1 ? {
                                    editingPreset?.parts.move(fromOffsets: IndexSet(integer: idx), toOffset: idx + 2)
                                    saveEditing()
                                } : nil
                            )
                        }
                    }
                    .listStyle(.bordered)

                    // Add part
                    HStack {
                        TextField("Add part...", text: $newPartName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { addPart() }
                        Button(action: addPart) {
                            Image(systemName: "plus.circle.fill").accessibilityLabel("Add part")
                        }
                        .disabled(newPartName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(12)

                    Divider()

                    HStack {
                        Menu("Reset to Template…") {
                            Button("Wind Band") {
                                editingPreset?.parts = EnsemblePresetStore.windBandTemplate
                                saveEditing()
                            }
                            Button("Jazz Band") {
                                editingPreset?.parts = EnsemblePresetStore.jazzTemplate
                                saveEditing()
                            }
                            Button("Orchestra") {
                                editingPreset?.parts = EnsemblePresetStore.orchestraTemplate
                                saveEditing()
                            }
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        Spacer()
                    }
                    .padding(12)
                }
            } else {
                VStack {
                    Text(presetStore.presets.isEmpty
                         ? "No presets — click + to create one"
                         : "Select a preset to edit")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Not about presets, but Combine is where the default paper shows: images, blank
        // pages, booklets fitted onto one sheet and the two-sided test sheet.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                PaperSizeSettingRow()
                    .padding(12)
            }
            .background(.bar)
        }
        .onAppear {
            if selectedId == nil || !presetStore.presets.contains(where: { $0.id == selectedId }) {
                selectedId = presetStore.presets.first?.id
            }
            editingPreset = presetStore.presets.first { $0.id == selectedId }
        }
        .onChange(of: selectedId) { _, newId in
            editingPreset = presetStore.presets.first { $0.id == newId }
        }
        .onChange(of: presetStore.presets) { _, updated in
            // If selection was lost (e.g. after rapid import), restore it
            if selectedId == nil || !updated.contains(where: { $0.id == selectedId }) {
                selectedId = updated.first?.id
            }
        }
        // Keep the right panel in sync when the store is changed externally
        // (e.g. "Save to Preset" from the sidebar while preferences is open).
        // Since saveEditing() always writes before this fires, reloading is safe.
        .onChange(of: presetStore.presets) { _, updated in
            guard let id = selectedId,
                  let fresh = updated.first(where: { $0.id == id }),
                  fresh != editingPreset else { return }
            editingPreset = fresh
        }
        .sheet(isPresented: $showingAddPreset) {
            NewPresetSheet { name, parts in
                presetStore.addPreset(name: name, parts: parts)
                selectedId = presetStore.presets.last?.id
                editingPreset = presetStore.presets.last
            }
        }
        .alert("Delete Preset?", isPresented: $showingDeleteConfirm) {
            Button("Delete", role: .destructive) {
                if let id = selectedId {
                    presetStore.deletePreset(id)
                    selectedId = presetStore.presets.first?.id
                    editingPreset = presetStore.presets.first
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let name = presetStore.presets.first(where: { $0.id == selectedId })?.name {
                Text("\"\(name)\" will be permanently deleted.")
            }
        }
    }

    private func addPart() {
        let trimmed = newPartName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        editingPreset?.parts.append(PresetPart(name: trimmed, copies: 1))
        saveEditing()
        newPartName = ""
    }

    private func saveEditing() {
        if let p = editingPreset { presetStore.updatePreset(p) }
    }
}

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

// MARK: - Drop Zone View (Shared)
struct DropZoneView: View {
    @ObservedObject var pdfManager: PDFManager
    var subtitle: String? = nil
    /// Opens a chosen or dropped PDF instead of `pdfManager.loadPDF` — for a tab whose model
    /// does more on opening (Split resets its split and checks for double pages).
    var onOpen: ((URL) -> Void)? = nil
    @State private var isTargeted = false

    private func open(_ url: URL) {
        if let onOpen { onOpen(url) } else { pdfManager.loadPDF(from: url) }
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 64))
                .foregroundColor(isTargeted ? .accentColor : .secondary)

            Text("Drop a PDF here")
                .font(.title2)
                .fontWeight(.medium)

            Text("or")
                .foregroundColor(.secondary)

            Button(action: selectPDF) {
                Label("Choose PDF", systemImage: "folder")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if let subtitle {
                Text(subtitle)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.gray.opacity(0.3),
                    style: StrokeStyle(lineWidth: 2, dash: [10])
                )
                .padding()
        )
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url = url else { return }
                DispatchQueue.main.async {
                    if url.pathExtension.lowercased() == "pdf" {
                        open(url)
                    } else {
                        showNSAlert(title: "Unsupported File Type",
                                    message: "This tab only accepts PDF files.",
                                    isError: true)
                    }
                }
            }
            return true
        }
    }
    
    private func selectPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.title = "Select PDF"
        
        beginPanelSheet(panel) { response in
            if response == .OK, let url = panel.url {
                open(url)
            }
        }
    }
}

// MARK: - PDF Page View
/// A page shown as a picture, fitted to the space on white — the Split and Rotate previews.
///
/// Deliberately not a `PDFView`. The preview is an image anyway (it can carry a stamp and a
/// rotation without touching the real page), and on recent macOS a `PDFView` showing a page
/// that's only an image runs Live Text recognition on it — every time the preview updated —
/// costing CPU and flooding the console with TextRecognition "Unable to find a valid E5"
/// warnings. An image view does none of that.
struct PDFPageView: View {
    let page: PDFPage?
    /// Extra clockwise rotation to show, in degrees (PDF convention), on top of the page's own.
    let rotation: Int
    /// Drawn into the preview image when set, so the Split tab can show what its output will
    /// look like. Nil elsewhere.
    var stamp: Stamp? = nil
    /// Put before "page N" when VoiceOver reads the preview ("Before", "After"). Nil: just the page.
    var accessibilityName: String? = nil

    /// What VoiceOver says for the picture: which page it is.
    private var accessibilityDescription: String {
        let page = page.flatMap { p in p.label.map { "page \($0)" } } ?? "page"
        return [accessibilityName, page].compactMap { $0 }.joined(separator: ", ").capitalizingFirstLetter()
    }

    /// What the picture depends on — re-rendered only when one of these changes.
    private struct Key: Equatable {
        let page: ObjectIdentifier?
        let rotation: Int
        let stamp: Stamp?
    }

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.white
            if page != nil, let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(4)
            }
        }
        // One picture to VoiceOver, named by its page.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(.isImage)
        // Renders when the page, rotation or stamp changes; the previous picture stays up
        // until the new one is ready, so stepping through pages doesn't flash blank.
        .task(id: Key(page: page.map(ObjectIdentifier.init), rotation: rotation, stamp: stamp)) {
            guard let page else { image = nil; return }
            // Draw off the main thread through Core Graphics, so paging through a big scan
            // with the arrow keys never waits on a page (#34). When the page changes again
            // before this one is ready, the task is cancelled and its picture dropped.
            if let source = page.scanRenderSource {
                let stamp = stamp, rotation = rotation
                let preview = await Task.detached(priority: .userInitiated) {
                    renderPagePreview(source, stamp: stamp, extraRotation: rotation)
                }.value
                guard !Task.isCancelled, let preview else { return }
                image = NSImage(cgImage: preview.image, size: preview.pointSize)
            } else {
                // A page built in memory has no Core Graphics page: PDFKit draws it, here.
                image = Self.render(page, rotation: rotation, stamp: stamp)
            }
        }
    }

    /// The page as it reads (its own rotation applied), at 2× for a sharp preview, with the
    /// stamp drawn in and any extra rotation applied.
    private static func render(_ page: PDFPage, rotation: Int, stamp: Stamp?) -> NSImage? {
        let mediaBox = page.bounds(for: .mediaBox)
        let own = ((page.rotation % 360) + 360) % 360
        let size = own == 90 || own == 270
            ? NSSize(width: mediaBox.height, height: mediaBox.width)
            : NSSize(width: mediaBox.width, height: mediaBox.height)
        guard size.width > 0, size.height > 0 else { return nil }
        var image = page.thumbnail(of: NSSize(width: size.width * 2, height: size.height * 2), for: .mediaBox)
        image.size = size   // points, so a stamp lands where it does on the real page
        if let stamp { image = imageWithStamp(image, stamp: stamp) }
        return rotated(image, clockwise: rotation)
    }

    /// `image` turned clockwise by a multiple of 90°.
    private static func rotated(_ image: NSImage, clockwise degrees: Int) -> NSImage {
        let turns = ((degrees % 360) + 360) % 360 / 90
        guard turns != 0, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let out = rotatedImage(cg, clockwise: degrees) else { return image }
        let pointSize = turns % 2 == 0 ? image.size : NSSize(width: image.size.height, height: image.size.width)
        return NSImage(cgImage: out, size: pointSize)
    }
}

/// A rendered page preview: the bitmap, and the size in points it stands for (the page as it
/// reads, so a stamp drawn on it lands where it does on the real page).
nonisolated struct PagePreviewImage: @unchecked Sendable {
    let image: CGImage
    let pointSize: CGSize
}

/// `PDFPageView`'s picture of a page, drawn through Core Graphics so it can run off the main
/// thread (`renderScan` touches no PDFKit). Twice the page's point size for a sharp preview,
/// the stamp drawn in, then any extra clockwise rotation applied.
nonisolated func renderPagePreview(_ source: ScanRenderSource, stamp: Stamp?, extraRotation: Int) -> PagePreviewImage? {
    let points = source.visualSize
    guard points.width > 0, points.height > 0,
          var image = renderScan(source, width: Int((points.width * 2).rounded())) else { return nil }
    if let stamp, stamp.isDrawable {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.scaleBy(x: CGFloat(image.width) / points.width, y: CGFloat(image.height) / points.height)
        drawStamp(stamp, in: ctx, pageBox: CGRect(origin: .zero, size: points))
        guard let stamped = ctx.makeImage() else { return nil }
        image = stamped
    }
    let turns = ((extraRotation % 360) + 360) % 360 / 90
    guard turns != 0 else { return PagePreviewImage(image: image, pointSize: points) }
    guard let turned = rotatedImage(image, clockwise: extraRotation) else { return nil }
    return PagePreviewImage(image: turned,
                            pointSize: turns % 2 == 0 ? points : CGSize(width: points.height, height: points.width))
}

/// `image` turned clockwise by a multiple of 90°; the same image when there's no turn.
nonisolated func rotatedImage(_ image: CGImage, clockwise degrees: Int) -> CGImage? {
    let turns = ((degrees % 360) + 360) % 360 / 90
    guard turns != 0 else { return image }
    let w = image.width, h = image.height
    let (outW, outH) = turns % 2 == 0 ? (w, h) : (h, w)
    guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    // Core Graphics is y-up, so a clockwise turn on screen is a negative angle here.
    ctx.translateBy(x: CGFloat(outW) / 2, y: CGFloat(outH) / 2)
    ctx.rotate(by: -CGFloat(turns) * .pi / 2)
    ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
    return ctx.makeImage()
}

// MARK: - PDF Manager
class PDFManager: ObservableObject {
    @Published var pdfDocument: PDFDocument?
    @Published var currentFileName: String?
    /// The file the user loaded. Retained so output dialogs can default to its folder
    /// (it survives in-place document rebuilds like A3 split / booklet reorder, which
    /// replace `pdfDocument` and would otherwise drop `PDFDocument.documentURL`).
    @Published var sourceURL: URL?

    func loadPDF(from url: URL) {
        guard let document = PDFDocument(url: url) else {
            print("Failed to load PDF")
            return
        }

        self.pdfDocument = document
        self.currentFileName = url.deletingPathExtension().lastPathComponent
        self.sourceURL = url
    }

    func clearPDF() {
        pdfDocument = nil
        currentFileName = nil
        sourceURL = nil
    }
    
    func saveRotatedPDF(to url: URL, baseRotation: RotationAngle, additionalRotationMode: RotationMode, additionalRotationAngle: RotationAngle, pageRotationOverrides: [Int: Int] = [:], completion: PDFAlertHandler) {
        guard let document = pdfDocument else { return }

        let newDocument = PDFDocument()

        for pageIndex in 0..<document.pageCount {
            guard let originalPage = document.page(at: pageIndex),
                  let page = originalPage.copy() as? PDFPage else { continue }

            let pageNumber = pageIndex + 1

            if baseRotation.degrees != 0 {
                page.rotation += baseRotation.degrees
            }

            // Per-page individual rotation (applied on top of the base rotation)
            let individualDegrees = pageRotationOverrides[pageIndex, default: 0]
            if individualDegrees != 0 {
                page.rotation += individualDegrees
            }

            let shouldApplyAdditional: Bool
            switch additionalRotationMode {
            case .odd:
                shouldApplyAdditional = pageNumber % 2 == 1
            case .even:
                shouldApplyAdditional = pageNumber % 2 == 0
            case .none:
                shouldApplyAdditional = false
            }

            if shouldApplyAdditional {
                page.rotation += additionalRotationAngle.degrees
            }

            newDocument.insert(page, at: pageIndex)
        }

        // `write(to:)` only answers true or false; this keeps the reason.
        if let problem = savePDFDocument(newDocument, to: url) {
            completion("Couldn’t Save the PDF", problem, true)
        } else {
            completion("PDF Saved Successfully", "Your rotated PDF has been saved to:\n\(url.path)", false)
        }
    }
    
    /// The files a split will write, named as Steps 2 and 3 show them. Shared by the Split tab's
    /// background save and `saveSplitPDF`; the writing is `writeSplitFiles` (Logic/SplitLogic.swift),
    /// shared with the command line, so all of them produce identical files.
    func splitPlans(baseFileName: String, customFileNames: [Int: String], pageToFileMapping: [Int: Int],
                    skippedPages: Set<Int> = [], separator: String = "_", partFolders: [Int: String] = [:]) -> [SplitFilePlan] {
        guard let document = pdfDocument else { return [] }
        let onlyFile = splitActiveFileCount(pageToFile: pageToFileMapping, skippedPages: skippedPages) == 1
        return splitFilePlans(pageToFile: pageToFileMapping, pageCount: document.pageCount,
                              skippedPages: skippedPages) { fileIndex in
            // "Sort into folders": a file's section/instrument folder, by file index.
            partFolderPath(splitOutputFileName(base: baseFileName, separator: separator,
                                               suffix: customFileNames[fileIndex] ?? "", fileIndex: fileIndex,
                                               onlyFile: onlyFile),
                           folder: partFolders[fileIndex])
        }
    }

    /// What to tell the user about a finished split save (not a cancelled one).
    static func splitSaveMessage(_ report: SplitWriteReport, folder: URL) -> (title: String, message: String, isError: Bool) {
        if report.failures.isEmpty {
            return ("PDF Split Successfully", "Created \(report.written.count) file(s) in:\n\(folder.path)", false)
        }
        let reasons = report.failures.map { "\($0.name): \($0.reason)" }.joined(separator: "\n")
        return (report.written.isEmpty ? "Save Failed" : "Partial Success",
                "Created \(report.written.count) file(s), but \(report.failures.count) failed:\n\(reasons)",
                true)
    }

    /// Writes the split on the calling thread. The Split tab saves in the background instead
    /// (`SplitView.writeInBackground`); this stays for callers that want the result at once.
    func saveSplitPDF(to folderURL: URL, baseFileName: String, customFileNames: [Int: String], pageToFileMapping: [Int: Int], skippedPages: Set<Int> = [], separator: String = "_", stampJob: StampJob? = nil, partFolders: [Int: String] = [:], completion: PDFAlertHandler) {
        guard let document = pdfDocument else { return }
        let plans = splitPlans(baseFileName: baseFileName, customFileNames: customFileNames,
                               pageToFileMapping: pageToFileMapping, skippedPages: skippedPages,
                               separator: separator, partFolders: partFolders)
        let report = writeSplitFiles(plans, from: document, to: folderURL, stampJob: stampJob)
        let outcome = Self.splitSaveMessage(report, folder: folderURL)
        completion(outcome.title, outcome.message, outcome.isError)
    }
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
