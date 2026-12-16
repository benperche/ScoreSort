//
//  CrashReports.swift
//  ScoreSort
//
//  A crash report offered on the next launch (#42). macOS writes a crash file for every crash,
//  `~/Library/Logs/DiagnosticReports/ScoreSort-<date>.ips` (moved into `Retired/` later): the
//  version, what went wrong and the stack. The next time ScoreSort opens it offers the newest
//  new one through Report a Problem's sheet, read in full, then copied or emailed by the
//  person. Nothing is sent by the app.
//
//  Why these files and not MetricKit: MetricKit's crash diagnostics (`MXCrashDiagnostic`) are
//  deprecated, their replacement (`DiagnosticReport`) needs macOS 27 while ScoreSort supports
//  14, and delivery isn't promised on the next launch. The .ips file is written as the app
//  dies, the same on every macOS ScoreSort runs on, and its parsing is testable.
//
//  Only what helps find the bug goes in the report, which the person reads before sending:
//  the version, macOS, the Mac's model, the error, any message (names hidden, `hidingNames`)
//  and a short stack — the frames where it stopped and ScoreSort's own frames, "…" for the
//  rest (AppKit's event loop and app startup are the same in every crash). Not the file's
//  paths, process list or anything else in it.
//
//  Released builds have their function names stripped, so ScoreSort's frames arrive as
//  addresses ("ScoreSort  0x62a28"). The report then carries the build's ID, which matches the
//  debug symbols kept in that release's archive (`release/<version>/ScoreSort.xcarchive/dSYMs`,
//  from `Scripts/release.sh`): `atos -o <dSYM> -arch arm64 -l <load address> <address>`.
//

import Foundation

/// What a crash file says, as much as the report shows.
nonisolated struct CrashReport: Equatable, Sendable {
    /// When it crashed.
    let date: Date
    let appVersion: String
    let build: String
    /// "macOS 27.2.1 (26B131)".
    let osVersion: String
    /// "Mac14,2".
    let model: String?
    /// "EXC_BAD_ACCESS (SIGSEGV), KERN_INVALID_ADDRESS at 0x0000000000000008".
    let exception: String
    /// "Segmentation fault: 11".
    let termination: String?
    /// Messages recorded with the crash (a Swift fatal error, an uncaught exception), names
    /// hidden.
    let messages: [String]
    /// The ScoreSort build's ID, when its frames are bare addresses: it finds the debug
    /// symbols that name them. Nil when the names were recorded.
    let binaryUUID: String?
    /// What the stack is: "Thread 0 (com.apple.main-thread)", or the uncaught exception's.
    let stackTitle: String
    /// "0  CoreFoundation  __CFCheckCFInfoPACSignature + 4", innermost first.
    let frames: [String]
    /// Built by Xcode for debugging (its code is in ScoreSort.debug.dylib): never offered,
    /// since the developer saw it in Xcode.
    let isDebugBuild: Bool

    /// Frames kept from the top of the stack, where it stopped.
    static let topFrames = 6
    /// The most frames read from a crash file.
    static let frameLimit = 128

    /// The report's opening lines.
    var header: [String] {
        var lines = ["ScoreSort \(appVersion) (build \(build)) quit unexpectedly, \(Self.dateFormatter.string(from: date))",
                     osVersion]
        if let model { lines.append("Mac: \(model)") }
        return lines
    }

    /// The crash: what went wrong, then the first `frameCount` frames of the stack.
    func body(frameCount: Int? = nil) -> String {
        var out = "What happened: \(exception)\n"
        if let termination { out += termination + "\n" }
        for message in messages { out += "Message: \(message)\n" }
        if let binaryUUID { out += "ScoreSort build ID: \(binaryUUID)\n" }
        let shown = frames.prefix(frameCount ?? frames.count)
        out += "\n\(stackTitle), innermost first:\n" + shown.joined(separator: "\n")
        if shown.count < frames.count { out += "\n(the rest left out to keep this short)" }
        return out
    }

    /// "16 Dec 2026 at 16:52:48", the same on every Mac.
    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy 'at' HH:mm:ss"
        return f
    }()
}

/// Reads a macOS crash file (.ips: a one-line JSON header, then the JSON report). Nil for
/// anything that isn't a ScoreSort crash (bug type 309) or can't be read.
nonisolated func parseCrashReport(_ text: String) -> CrashReport? {
    guard let newline = text.firstIndex(of: "\n"),
          let header = jsonObject(text[..<newline]),
          let body = jsonObject(text[text.index(after: newline)...]),
          header["bug_type"] as? String == "309",
          header["bundleID"] as? String == "benperche.ScoreSort" else { return nil }

    let images = body["usedImages"] as? [[String: Any]] ?? []
    let threads = body["threads"] as? [[String: Any]] ?? []
    let faulting = body["faultingThread"] as? Int ?? 0

    // An uncaught exception's backtrace says more than the thread that then called abort().
    let stack: (title: String, frames: [[String: Any]])
    if let backtrace = body["lastExceptionBacktrace"] as? [[String: Any]], !backtrace.isEmpty {
        stack = ("The uncaught exception", backtrace)
    } else {
        let thread = faulting < threads.count ? threads[faulting] : [:]
        let queue = (thread["queue"] as? String).map { " (\($0))" } ?? ""
        stack = ("Thread \(faulting)\(queue), where it stopped", thread["frames"] as? [[String: Any]] ?? [])
    }
    let appImages = Set(images.indices.filter { images[$0]["CFBundleIdentifier"] as? String == "benperche.ScoreSort" })
    let read = Array(stack.frames.prefix(CrashReport.frameLimit))
    func isApp(_ frame: [String: Any]) -> Bool { (frame["imageIndex"] as? Int).map(appImages.contains) ?? false }
    // The top of the stack and ScoreSort's own frames; "…" for each run left out.
    var frames: [String] = []
    for (i, frame) in read.enumerated() {
        if i < CrashReport.topFrames || isApp(frame) {
            frames.append(crashFrameLine(i, frame, images: images))
        } else if frames.last != "…" {
            frames.append("…")
        }
    }
    if frames.last == "…" { frames.removeLast() }
    let namesMissing = read.contains { isApp($0) && $0["symbol"] == nil }

    let exceptionInfo = body["exception"] as? [String: Any] ?? [:]
    var exception = exceptionInfo["type"] as? String ?? "Unknown"
    if let signal = exceptionInfo["signal"] as? String { exception += " (\(signal))" }
    if let subtype = exceptionInfo["subtype"] as? String { exception += ", \(subtype)" }

    // "asi": application-specific information, by library. Swift's fatal errors and uncaught
    // exceptions put their message here; it can quote a file name, so names are hidden.
    let asi = body["asi"] as? [String: Any] ?? [:]
    let messages = asi.keys.sorted().flatMap { key in
        (asi[key] as? [String] ?? []).map { hidingNames($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }.filter { !$0.isEmpty }

    let app = images.first { $0["CFBundleIdentifier"] as? String == "benperche.ScoreSort" && $0["name"] as? String == "ScoreSort" }
    let info = body["bundleInfo"] as? [String: Any] ?? [:]
    let os = body["osVersion"] as? [String: Any]
    let osVersion = os.flatMap { os in (os["train"] as? String).map { "\($0) (\(os["build"] as? String ?? "?"))" } }

    return CrashReport(
        date: crashDate(body["captureTime"] as? String ?? header["timestamp"] as? String) ?? Date.distantPast,
        appVersion: info["CFBundleShortVersionString"] as? String ?? header["app_version"] as? String ?? "?",
        build: info["CFBundleVersion"] as? String ?? header["build_version"] as? String ?? "?",
        osVersion: osVersion ?? header["os_version"] as? String ?? "macOS ?",
        model: body["modelCode"] as? String,
        exception: exception,
        termination: (body["termination"] as? [String: Any])?["indicator"] as? String,
        messages: messages,
        binaryUUID: namesMissing ? app?["uuid"] as? String : nil,
        stackTitle: stack.title,
        frames: frames,
        isDebugBuild: images.contains { $0["name"] as? String == "ScoreSort.debug.dylib" })
}

/// "4  ScoreSort  ScoreSortEntry.main() + 764 (Entry.swift:24)", or the offset when the
/// function's name wasn't recorded.
private nonisolated func crashFrameLine(_ index: Int, _ frame: [String: Any], images: [[String: Any]]) -> String {
    let imageIndex = frame["imageIndex"] as? Int ?? -1
    let image = imageIndex >= 0 && imageIndex < images.count ? images[imageIndex]["name"] as? String ?? "???" : "???"
    var what: String
    if let symbol = frame["symbol"] as? String {
        what = symbol
        if let at = frame["symbolLocation"] as? Int, at > 0 { what += " + \(at)" }
    } else {
        what = "0x" + String(frame["imageOffset"] as? Int ?? 0, radix: 16)
    }
    if let file = frame["sourceFile"] as? String, let line = frame["sourceLine"] as? Int {
        what += " (\((file as NSString).lastPathComponent):\(line))"
    }
    return "\(index)  \(image)  \(what)"
}

private nonisolated func jsonObject(_ text: Substring) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
}

/// "2026-12-16 16:52:48.1888 +1100" (any number of decimals, or none).
private nonisolated func crashDate(_ text: String?) -> Date? {
    guard let parts = text?.split(separator: " "), parts.count == 3 else { return nil }
    let time = parts[1].split(separator: ".").first.map(String.init) ?? String(parts[1])
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    return f.date(from: "\(parts[0]) \(time) \(parts[2])")
}

// MARK: - Finding them

/// Where macOS keeps crash files: new ones, and older ones it has moved aside.
nonisolated let crashReportFolders: [URL] = {
    let reports = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
    return [reports, reports.appendingPathComponent("Retired", isDirectory: true)]
}()

/// ScoreSort's crashes in `folders` written after `date`, newest first, leaving out debug
/// builds. Files that can't be read are skipped.
nonisolated func crashReports(in folders: [URL], after date: Date,
                              fileManager: FileManager = .default) -> [CrashReport] {
    var found: [(modified: Date, report: CrashReport)] = []
    for folder in folders {
        let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix("ScoreSort-") && file.pathExtension == "ips" {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified > date,
                  let text = try? String(contentsOf: file, encoding: .utf8),
                  let report = parseCrashReport(text), !report.isDebugBuild else { continue }
            found.append((modified, report))
        }
    }
    return found.sorted { $0.modified > $1.modified }.map(\.report)
}

/// Where ScoreSort remembers when it last looked for crashes (UserDefaults, a `Date`).
let crashReportsCheckedKey = "crashReportsCheckedUntil"

/// The crash report to offer at launch, if any: the newest crash since the last look
/// (`since`), with how many earlier ones there were. With no last look (`nil`, the very first
/// launch) nothing is offered, so crashes from before this feature, or another copy, aren't
/// brought up.
nonisolated func crashReportToOffer(since: Date?, folders: [URL]) -> (report: CrashReport, earlier: Int)? {
    guard let since else { return nil }
    let found = crashReports(in: folders, after: since)
    guard let newest = found.first else { return nil }
    return (newest, found.count - 1)
}
