//
//  ReportProblemView.swift
//  ScoreSort
//
//  Help ▸ Report a Problem… (#20): shows exactly what would be shared, then copies it or opens
//  a new email in the user's own mail app. ScoreSort sends nothing itself. The report is built
//  in `Logic/Diagnostics.swift`. The same sheet offers a crash report when ScoreSort opens
//  after a crash (#42, `Logic/CrashReports.swift`).
//

import SwiftUI
import AppKit

struct ReportProblemView: View {
    let report: ProblemReport
    let onClose: () -> Void

    @State private var status: (text: String, isError: Bool)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let crash = report.crash {
                Text("ScoreSort Quit Unexpectedly")
                    .font(.title2.weight(.semibold))

                Text("ScoreSort crashed the last time it was open (\(CrashReport.dateFormatter.string(from: crash.date))). Sending this report helps get it fixed. **Email Report** starts a new email in your mail app with the details below filled in. Add what you were doing, then send it yourself. ScoreSort doesn\u{2019}t send anything on its own.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Report a Problem")
                    .font(.title2.weight(.semibold))

                Text("Something not working? **Email Report** starts a new email in your mail app with the details below filled in. Add what you were doing, then send it yourself. ScoreSort doesn\u{2019}t send anything on its own.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Names of your files and folders are left out. This is everything the email will contain:")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                Text(report.text)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 180, maxHeight: 320)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            .accessibilityLabel("The report")

            if let status {
                Label(status.text, systemImage: status.isError ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(status.isError ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Copy Report") { copy() }
                Spacer()
                Button(report.crash == nil ? "Close" : "Not Now", action: onClose)
                    .keyboardShortcut(.cancelAction)
                Button("Email Report\u{2026}") { email() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.text, forType: .string)
        status = ("Copied. You can paste it into an email to \(problemReportAddress).", false)
    }

    private func email() {
        guard let url = report.emailURL, NSWorkspace.shared.urlForApplication(toOpen: url) != nil,
              NSWorkspace.shared.open(url) else {
            status = ("No mail app is set up on this Mac. Choose Copy Report, then paste it into an email to \(problemReportAddress).", true)
            return
        }
        onClose()
    }
}
