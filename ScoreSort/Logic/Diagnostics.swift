//
//  Diagnostics.swift
//  ScoreSort
//
//  What went wrong, for Help ▸ Report a Problem (#20). Every message ScoreSort shows the
//  user is noted here (`DiagnosticLog`), with file and folder names taken out, and written to
//  the system log for Console. Report a Problem turns this session's notes into a report the
//  user reads in full, then copies or emails themselves.
//
//  Nothing is ever sent by the app, and it makes no network request for this: the email is a
//  new message in the user's own mail app, which they send or don't. `PrivacyInfo.xcprivacy`
//  ("collects nothing") stays true.
//
//  Names are personal — students, schools — so they're hidden before a note is kept, not when
//  the report is made: nothing with a name in it is held for the report at all. The system
//  log gets the full message, marked private, so macOS hides it there too.
//
//  No view state; unit-tested directly.
//

import Foundation
import os

/// Where Report a Problem's email goes. Forwarded to the developer's inbox, so it can change
/// without anyone's reports going astray.
nonisolated let problemReportAddress = "scoresort@benperche.com"

/// The system log for command-line and AI-assistant commands (Console, category "command").
/// They run in their own process, so they never reach the app's report; arguments and messages
/// are private there, since they name files.
nonisolated let commandLog = Logger(subsystem: "benperche.ScoreSort", category: "command")

/// One thing ScoreSort told the user.
nonisolated struct DiagnosticEntry: Equatable, Sendable {
    enum Level: String, Sendable {
        /// Something went wrong (an error alert).
        case problem
        /// Anything else the user was told: a result, a warning, a refusal.
        case note
    }
    let date: Date
    let level: Level
    /// The part of the app on screen: a tab's name, "Settings", "Command".
    let area: String
    /// The title and message, with names hidden (`hidingNames`).
    let text: String
}

/// This session's notes, oldest first, kept in memory (the last `capacity`). Safe from any
/// thread: saving runs off the main thread.
nonisolated final class DiagnosticLog: @unchecked Sendable {
    static let shared = DiagnosticLog()

    let capacity: Int
    private let lock = NSLock()
    private var entries: [DiagnosticEntry] = []
    private var area = "Combine PDFs"
    private let logger = Logger(subsystem: "benperche.ScoreSort", category: "messages")

    init(capacity: Int = 200) {
        self.capacity = capacity
    }

    /// The part of the app now on screen; later notes are filed under it.
    var currentArea: String {
        get { lock.withLock { area } }
        set { lock.withLock { area = newValue } }
    }

    /// Notes what the user was told. `area` overrides the part on screen.
    func record(_ level: DiagnosticEntry.Level, title: String, message: String = "",
                area: String? = nil, at date: Date = Date()) {
        let full = message.isEmpty ? title : "\(title): \(message)"
        switch level {
        case .problem: logger.error("\(title, privacy: .public): \(message, privacy: .private)")
        case .note:    logger.notice("\(title, privacy: .public): \(message, privacy: .private)")
        }
        let entry = DiagnosticEntry(date: date, level: level, area: area ?? currentArea,
                                    text: hidingNames(full))
        lock.withLock {
            entries.append(entry)
            if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        }
    }

    var all: [DiagnosticEntry] { lock.withLock { entries } }
}

// MARK: - Hiding names

/// Placeholder for a hidden name or path.
nonisolated let hiddenNameMark = "[name]"

/// `text` with file and folder names taken out, as far as they can be recognised: anything in
/// quotes (ScoreSort quotes the names it shows), paths in the home folder, on other disks and
/// in temporary folders, file names with a document or picture extension, and the name before
/// the colon on a "File.pdf: reason" line. Best effort — the user still reads the report before
/// it goes anywhere.
nonisolated func hidingNames(_ text: String) -> String {
    var result = text
    // Paths first: a path can hold quotes' worth of names. It runs to the end of the line, a
    // quote, or a ": " / ", " / a full stop that ends the sentence.
    result = replacing(#"(?:~|/(?:Users|Volumes|private|var|tmp))/[^\n“”"]*?(?=$|\n|[“”"]|: |, |\.(?:\s|$))"#,
                       in: result, with: hiddenNameMark)
    // Quoted names, curly and straight.
    result = replacing(#"“[^”\n]*”"#, in: result, with: "“\(hiddenNameMark)”")
    result = replacing(#""[^"\n]*""#, in: result, with: "\"\(hiddenNameMark)\"")
    // "Some Part.pdf: reason" — a list of files that failed, one per line.
    result = replacing(#"(?m)^[^\n:]*\.(?:pdf|jpe?g|png|tiff?|heic|bmp|gif|json)(?=:)"#,
                       in: result, with: hiddenNameMark, caseInsensitive: true)
    // Any other file name, as far back as the last space.
    result = replacing(#"[^\s“”"/]+\.(?:pdf|jpe?g|png|tiff?|heic|bmp|gif|json)\b"#,
                       in: result, with: hiddenNameMark, caseInsensitive: true)
    return result
}

private nonisolated func replacing(_ pattern: String, in text: String, with template: String,
                                   caseInsensitive: Bool = false) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern,
                                               options: caseInsensitive ? [.caseInsensitive] : []) else { return text }
    let escaped = NSRegularExpression.escapedTemplate(for: template)
    return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                          withTemplate: escaped)
}

// MARK: - The report

/// What Report a Problem shows, copies and emails. Made when the menu item is chosen.
nonisolated struct ProblemReport: Identifiable, Sendable {
    let id = UUID()
    /// About the Mac and the app: one line each.
    let header: [String]
    let entries: [DiagnosticEntry]
    /// A crash offered on the next launch (#42, `Logic/CrashReports.swift`): the report is the
    /// crash instead of this session's messages.
    var crash: CrashReport? = nil
    /// Crashes since the last launch before the one shown.
    var earlierCrashes = 0

    /// The report of a crash, offered when ScoreSort next opens.
    static func crash(_ crash: CrashReport, earlier: Int) -> ProblemReport {
        ProblemReport(header: crash.header, entries: [], crash: crash, earlierCrashes: earlier)
    }

    /// The details of this Mac and this copy of ScoreSort, with `entries`.
    static func current(tab: String, paper: String, entries: [DiagnosticEntry]) -> ProblemReport {
        let info = ScoreSortEntry.appBundle.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return ProblemReport(header: [
            "ScoreSort \(version) (build \(build))",
            // "Version 27.2.1 (Build 26B131)" → "macOS 27.2.1 (Build 26B131)"
            "macOS " + ProcessInfo.processInfo.operatingSystemVersionString
                .replacingOccurrences(of: "Version ", with: ""),
            "Mac: \(macDescription())",
            "On screen: \(tab)",
            "Paper size: \(paper)",
        ], entries: entries)
    }

    /// The whole report.
    var text: String { text(maxLength: nil) }

    /// The report, leaving out the oldest notes until it's at most `maxLength` characters (a
    /// pre-filled email has to stay short). Says how many were left out.
    func text(maxLength: Int?) -> String {
        if let crash { return crashText(crash, maxLength: maxLength) }
        let lines = entries.map(Self.line)
        var kept = lines.count
        func build(_ count: Int) -> String {
            var out = header.joined(separator: "\n") + "\n\n"
            if lines.isEmpty {
                out += "ScoreSort hasn't shown any messages since it was opened."
                return out
            }
            out += "What ScoreSort told you since it was opened, oldest first:\n"
            let left = lines.count - count
            if left > 0 {
                out += "(\(left) earlier \(left == 1 ? "message" : "messages") left out to keep this short. Copy Report in ScoreSort has them all.)\n"
            }
            out += lines.suffix(count).joined(separator: "\n")
            return out
        }
        guard let maxLength else { return build(kept) }
        var result = build(kept)
        while result.count > maxLength && kept > 0 {
            kept -= 1
            result = build(kept)
        }
        return result
    }

    /// A crash's report, leaving out the outermost frames until it fits `maxLength`.
    private func crashText(_ crash: CrashReport, maxLength: Int?) -> String {
        func build(_ frames: Int) -> String {
            var out = header.joined(separator: "\n") + "\n"
            if earlierCrashes > 0 {
                out += "(It also crashed \(earlierCrashes) other \(earlierCrashes == 1 ? "time" : "times") since it was last opened.)\n"
            }
            return out + "\n" + crash.body(frameCount: frames)
        }
        var kept = crash.frames.count
        var result = build(kept)
        while let maxLength, result.count > maxLength, kept > 0 {
            kept -= 1
            result = build(kept)
        }
        return result
    }

    /// "14:02:13  Split PDF  ⚠︎ Couldn’t Save: …", on one line.
    static func line(_ entry: DiagnosticEntry) -> String {
        let time = timeFormatter.string(from: entry.date)
        let flat = entry.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let short = flat.count > 400 ? String(flat.prefix(400)) + "…" : flat
        let mark = entry.level == .problem ? "Problem" : "Note"
        return "\(time)  \(entry.area)  \(mark): \(short)"
    }

    /// 24-hour "14:02:13", the same on every Mac (a 12-hour clock would drop am/pm here).
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// The email's opening, before the report: a place to say what happened.
    static let emailIntro = """
    What were you doing, and what went wrong?


    ——— Details from ScoreSort (names of your files and folders are left out) ———

    """

    /// The longest report a pre-filled email carries. Some mail apps — webmail opened from a
    /// link especially — cut off a long one.
    static let emailReportLength = 1_500

    /// A crash email's opening.
    static let crashEmailIntro = """
    What were you doing when ScoreSort quit?


    ——— Details from ScoreSort (names of your files and folders are left out) ———

    """

    /// A new email to `problemReportAddress` with the report filled in, for the user's mail app.
    var emailURL: URL? {
        let subject: String
        if let crash {
            subject = "Crash report: ScoreSort \(crash.appVersion) (build \(crash.build))"
        } else {
            subject = "Problem report: \(header.first ?? "ScoreSort")"
        }
        let body = (crash == nil ? Self.emailIntro : Self.crashEmailIntro) + text(maxLength: Self.emailReportLength)
        return mailtoURL(to: problemReportAddress, subject: subject, body: body)
    }
}

/// A mailto: link. Everything but letters and digits is percent-encoded, so a "+" or "&" in the
/// text can't be read as anything else.
nonisolated func mailtoURL(to address: String, subject: String, body: String) -> URL? {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
    return URL(string: "mailto:\(address)?subject=\(encode(subject))&body=\(encode(body))")
}

/// "Apple silicon (Mac15,3)" — the kind of chip and the model identifier, nothing personal.
nonisolated func macDescription() -> String {
    #if arch(arm64)
    let chip = "Apple silicon"
    #else
    let chip = "Intel"
    #endif
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    guard size > 0 else { return chip }
    var model = [CChar](repeating: 0, count: size)
    sysctlbyname("hw.model", &model, &size, nil, 0)
    return "\(chip) (\(String(cString: model)))"
}
