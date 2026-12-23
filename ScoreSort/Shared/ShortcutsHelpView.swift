//
//  ShortcutsHelpView.swift
//  ScoreSort
//
//  The keyboard shortcuts panel (Help ▸ Keyboard Shortcuts…, ⌘`): the complete reference
//  for the bare keys and editing keys each tab handles itself.
//  Moved out of the main file (ScoreSortApp.swift) in #16; one module, so nothing imports it.
//

import SwiftUI
@preconcurrency import PDFKit
import UniformTypeIdentifiers
import Combine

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
                    shortcutRow("1 – 9", "Set the stride (pages per file)")
                    shortcutRow("R", "Re-stride: apply stride from here to the end")
                    shortcutRow("⌫", "Skip the current page / output file")
                    shortcutRow("⌘Z / ⇧⌘Z", "Undo / Redo split edits")
                    shortcutRow("↩", "Next step (Name Files)")
                    shortcutRow("⎋", "Back to the previous step")
                }

                shortcutSection("Rotate Pages") {
                    shortcutRow("← / →", "Previous / next page")
                    shortcutRow("⌘← / ⌘→", "First / last page")
                    shortcutRow(", / .", "Rotate current page left / right (also ⌘L / ⌘R)")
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
