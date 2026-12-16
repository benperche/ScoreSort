//
//  DiagnosticsTests.swift
//  ScoreSortTests
//
//  #20: Report a Problem. What ScoreSort told the user is noted with file and folder names
//  hidden, and the report — which the user reads before copying or emailing it — holds the
//  versions, the Mac and those notes, cut to fit an email.
//

import Testing
import Foundation
import SwiftUI
import AppKit
@testable import ScoreSort

@Suite("Report a Problem (#20)")
@MainActor
struct DiagnosticsTests {

    // MARK: Hiding names

    @Test("Quoted names, paths and file names are hidden; the rest is kept")
    func hidesNames() {
        #expect(hidingNames("Nothing was saved, and “Jane Citizen – Flute.pdf” is as it was.")
                == "Nothing was saved, and “[name]” is as it was.")
        #expect(hidingNames("Couldn’t open \"Year 7 Band\".") == "Couldn’t open \"[name]\".")
        #expect(hidingNames("couldn't be put in /Users/jane/Music/Hornsby North/Parts: disk full")
                == "couldn't be put in [name]: disk full")
        #expect(hidingNames("Saved in ~/Documents/St Ives Band.") == "Saved in [name].")
        #expect(hidingNames("Stamped 3 file(s) in:\n/Volumes/School/Concert 2026")
                == "Stamped 3 file(s) in:\n[name]")
        #expect(hidingNames("01 - Jane Flute.pdf: The file couldn’t be opened.")
                == "[name]: The file couldn’t be opened.")
        #expect(hidingNames("Open Scan_0042.JPG again") == "Open [name] again")
        // Nothing personal: unchanged, apostrophes and all.
        let plain = "ScoreSort couldn’t put the pages together. Try opening the PDF again: it may be damaged."
        #expect(hidingNames(plain) == plain)
    }

    @Test("Real messages lose their names")
    func realMessages() {
        let readOnly = hidingNames(readOnlyLocationMessage(folderName: "Jane Citizen’s Parts"))
        #expect(!readOnly.contains("Jane"))
        #expect(readOnly.contains("doesn’t have permission to rename files in “[name]”"))

        let unreadable = hidingNames(unreadableFilesMessage([
            URL(fileURLWithPath: "/Users/jane/Band/Jane Citizen Flute.pdf"),
            URL(fileURLWithPath: "/Users/jane/Band/Tom Smith Clarinet 1.pdf"),
        ]))
        #expect(!unreadable.contains("Jane") && !unreadable.contains("Tom"))
        #expect(unreadable.contains("couldn't read these files"))
    }

    // MARK: The log

    @Test("A note keeps the hidden text, the area and the level; the oldest go first")
    func log() {
        let log = DiagnosticLog(capacity: 3)
        log.currentArea = "Split PDF"
        log.record(.problem, title: "Couldn’t Save", message: "“Jane Flute.pdf” wasn’t saved.")
        log.record(.note, title: "Connected", area: "Settings ▸ AI Assistants")
        #expect(log.all.count == 2)
        #expect(log.all[0] == DiagnosticEntry(date: log.all[0].date, level: .problem, area: "Split PDF",
                                              text: "Couldn’t Save: “[name]” wasn’t saved."))
        #expect(log.all[1].area == "Settings ▸ AI Assistants" && log.all[1].text == "Connected")
        for n in 1...3 { log.record(.note, title: "Note \(n)") }
        #expect(log.all.map(\.text) == ["Note 1", "Note 2", "Note 3"])
    }

    @Test("The app's alerts are noted, and the tab on screen names them")
    func alertsAreNoted() {
        let state = AppState()
        state.selectedTab = AppTab.stamp.rawValue
        #expect(DiagnosticLog.shared.currentArea == "Stamp")
        #expect(AppState.areaName(forTab: AppTab.split.rawValue) == "Split PDF")
    }

    // MARK: The report

    private func entry(_ text: String, _ level: DiagnosticEntry.Level = .problem, minute: Int = 0) -> DiagnosticEntry {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 14, minute: minute, second: 5))!
        return DiagnosticEntry(date: date, level: level, area: "Combine PDFs", text: text)
    }

    @Test("The report has the app, the Mac and what ScoreSort said, one line each")
    func reportText() {
        let report = ProblemReport.current(tab: "Combine PDFs", paper: "A4",
                                           entries: [entry("Couldn’t Save:\n\nDisk full."), entry("Created", .note, minute: 1)])
        let text = report.text
        #expect(text.hasPrefix("ScoreSort "))
        #expect(text.contains("(build "))
        #expect(text.contains("macOS "))
        #expect(text.contains("Mac: Apple silicon") || text.contains("Mac: Intel"))
        #expect(text.contains("On screen: Combine PDFs"))
        #expect(text.contains("Paper size: A4"))
        #expect(text.contains("14:00:05  Combine PDFs  Problem: Couldn’t Save: Disk full."))
        #expect(text.contains("14:01:05  Combine PDFs  Note: Created"))

        let empty = ProblemReport.current(tab: "Stamp", paper: "Letter", entries: []).text
        #expect(empty.contains("hasn't shown any messages"))
    }

    @Test("A long report keeps the newest notes and says how many it left out")
    func trimming() {
        let entries = (0..<40).map { entry("Problem number \($0) " + String(repeating: "x", count: 80), minute: $0 % 60) }
        let report = ProblemReport(header: ["ScoreSort 9.9 (build 1)"], entries: entries)
        let short = report.text(maxLength: 1_500)
        #expect(short.count <= 1_500)
        #expect(short.contains("Problem number 39"))
        #expect(!short.contains("Problem number 0 "))
        #expect(short.contains("earlier messages left out"))
        #expect(report.text.contains("Problem number 0 "))
        #expect(!report.text.contains("left out"))
    }

    @Test("The email goes to the report address, with the report and room to say what happened")
    func email() throws {
        let report = ProblemReport(header: ["ScoreSort 1.12.0 (build 17)", "macOS 27"],
                                   entries: [entry("A & B + C = “[name]”?")])
        let url = try #require(report.emailURL)
        #expect(url.scheme == "mailto")
        let raw = url.absoluteString
        #expect(raw.hasPrefix("mailto:\(problemReportAddress)?subject="))
        #expect(!raw.contains("+") && raw.components(separatedBy: "&").count == 2)   // only the one separator
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["subject"] == "Problem report: ScoreSort 1.12.0 (build 17)")
        let body = try #require(items["body"])
        #expect(body.hasPrefix("What were you doing"))
        #expect(body.contains("A & B + C = “[name]”?"))
        #expect(body.contains("macOS 27"))
    }

    @Test("The sheet builds")
    func sheet() {
        let host = NSHostingView(rootView: ReportProblemView(
            report: ProblemReport.current(tab: "Split PDF", paper: "A4", entries: [entry("Oops")]), onClose: {}))
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 500)
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize
    }
}
