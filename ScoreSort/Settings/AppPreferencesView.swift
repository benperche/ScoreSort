//
//  AppPreferencesView.swift
//  ScoreSort
//
//  The Settings window's root (`AppPreferencesView`: Combiner, Renamer, AI Assistants), and
//  Settings ▸ Combiner's paper-size row.
//  Moved out of the main file (ScoreSortApp.swift) in #16; one module, so nothing imports it.
//

import SwiftUI
@preconcurrency import PDFKit
import UniformTypeIdentifiers
import Combine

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
