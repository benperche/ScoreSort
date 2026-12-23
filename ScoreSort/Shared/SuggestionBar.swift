//
//  SuggestionBar.swift
//  ScoreSort
//
//  The bar that offers to read the part names off the pages, across the top of Split's
//  Step 1 (Suggest Splits) and Bulk Part Rename (Suggest Names).
//

import SwiftUI

/// An icon and a line of text on a tinted strip, with the buttons that go with it.
struct SuggestionBar<Buttons: View>: View {
    let text: String
    /// Pages read so far, as a fraction, while reading.
    var progress: Double? = nil
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.viewfinder")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            if let progress {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 140)
            }
            Spacer(minLength: 12)
            buttons
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.10))
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// The small × that puts a bar away.
struct BarDismissButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").foregroundStyle(.secondary).accessibilityLabel("Dismiss")
        }
        .buttonStyle(.plain)
        .help("Dismiss")
    }
}
