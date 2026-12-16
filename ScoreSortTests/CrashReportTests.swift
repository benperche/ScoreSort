//
//  CrashReportTests.swift
//  ScoreSortTests
//
//  #42: after a crash, ScoreSort offers macOS's crash file as a report on the next launch.
//  The fixtures follow real ScoreSort .ips files (macOS 27.2.1): a one-line JSON header, then
//  the JSON report.
//

import Testing
import Foundation
@testable import ScoreSort

@Suite("Crash reports on the next launch (#42)")
@MainActor
struct CrashReportTests {

    /// A crash file as macOS writes it, trimmed to the parts the report reads, plus some it
    /// mustn't (paths, the process list).
    private func ips(debug: Bool = false, bugType: String = "309", bundle: String = "benperche.ScoreSort",
                     asi: [String: [String]]? = nil, exceptionBacktrace: Bool = false, frames: Int = 6,
                     namesKept: Bool = false) -> String {
        let header: [String: Any] = [
            "app_name": "ScoreSort", "timestamp": "2026-12-16 16:52:51.00 +1100", "app_version": "1.11.0",
            "build_version": "16", "bundleID": bundle, "bug_type": bugType,
            "os_version": "macOS 27.2.1 (26B131)", "name": "ScoreSort",
        ]
        var images: [[String: Any]] = [
            ["source": "P", "arch": "arm64", "CFBundleShortVersionString": "1.11.0", "CFBundleIdentifier": "benperche.ScoreSort",
             "uuid": "ae3072d5-e061-34fe-a9af-b11dc413720b", "path": "/Applications/ScoreSort.app/Contents/MacOS/ScoreSort",
             "name": "ScoreSort", "CFBundleVersion": "16"],
            ["name": "CoreFoundation", "path": "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"],
            ["name": "Foundation"],
        ]
        if debug { images.append(["name": "ScoreSort.debug.dylib", "path": "/Users/jane/Library/Developer/Xcode/DerivedData/x/ScoreSort.debug.dylib"]) }
        var stack: [[String: Any]] = [
            ["imageOffset": 1426308, "symbol": "__CFCheckCFInfoPACSignature", "symbolLocation": 4, "imageIndex": 1],
            ["imageOffset": 870600, "symbol": "-[NSUserDefaults(NSUserDefaults) addSuiteNamed:]", "symbolLocation": 56, "imageIndex": 2],
            ["imageOffset": 406568, "sourceLine": 66, "sourceFile": "/Users/jane/ScoreSort/CLI/Entry.swift",
             "symbol": "static ScoreSortEntry.runAsCommandNotApp()", "symbolLocation": 2856, "imageIndex": 0],
            namesKept ? ["imageOffset": 403540, "symbol": "main", "imageIndex": 0] : ["imageOffset": 403540, "imageIndex": 0],
        ]
        // Deeper down: the system's frames, with one of ScoreSort's every tenth.
        while stack.count < frames {
            let n = stack.count
            stack.append(n % 10 == 0
                ? ["imageOffset": 5000 + n, "symbol": "SplitModel.load(from:)", "symbolLocation": n, "imageIndex": 0]
                : ["imageOffset": 4096 + n, "symbol": "start", "symbolLocation": 0, "imageIndex": 1])
        }
        var body: [String: Any] = [
            "procPath": "/Applications/ScoreSort.app/Contents/MacOS/ScoreSort", "modelCode": "Mac14,2",
            "captureTime": "2026-12-16 16:52:48.1888 +1100",
            "osVersion": ["train": "macOS 27.2.1", "build": "26B131", "releaseType": "User"],
            "bundleInfo": ["CFBundleShortVersionString": "1.11.0", "CFBundleVersion": "16", "CFBundleIdentifier": "benperche.ScoreSort"],
            "exception": ["codes": "0x1, 0x8", "type": "EXC_BAD_ACCESS", "signal": "SIGSEGV", "subtype": "KERN_INVALID_ADDRESS at 0x0000000000000008"],
            "termination": ["code": 11, "namespace": "SIGNAL", "indicator": "Segmentation fault: 11"],
            "faultingThread": 1,
            "threads": [["id": 1, "frames": [["imageOffset": 1, "imageIndex": 1]]],
                        ["id": 2, "triggered": true, "queue": "com.apple.main-thread", "frames": stack]],
            "usedImages": images,
        ]
        if let asi { body["asi"] = asi }
        if exceptionBacktrace { body["lastExceptionBacktrace"] = [["imageOffset": 9, "symbol": "objc_exception_throw", "symbolLocation": 60, "imageIndex": 1]] }
        func json(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
        return json(header) + "\n" + json(body)
    }

    @Test("A crash file becomes the version, the error and the crashed thread's stack")
    func parses() throws {
        let crash = try #require(parseCrashReport(ips()))
        #expect(crash.appVersion == "1.11.0" && crash.build == "16")
        #expect(crash.osVersion == "macOS 27.2.1 (26B131)")
        #expect(crash.model == "Mac14,2")
        #expect(crash.exception == "EXC_BAD_ACCESS (SIGSEGV), KERN_INVALID_ADDRESS at 0x0000000000000008")
        #expect(crash.termination == "Segmentation fault: 11")
        #expect(crash.binaryUUID == "ae3072d5-e061-34fe-a9af-b11dc413720b")
        #expect(crash.stackTitle == "Thread 1 (com.apple.main-thread), where it stopped")
        #expect(crash.frames[0] == "0  CoreFoundation  __CFCheckCFInfoPACSignature + 4")
        #expect(crash.frames[2] == "2  ScoreSort  static ScoreSortEntry.runAsCommandNotApp() + 2856 (Entry.swift:66)")
        #expect(crash.frames[3] == "3  ScoreSort  0x" + String(403540, radix: 16))
        #expect(!crash.isDebugBuild)
        var noon = DateComponents(timeZone: TimeZone(secondsFromGMT: 11 * 3600), year: 2026, month: 12, day: 16, hour: 16, minute: 52, second: 48)
        noon.calendar = Calendar(identifier: .gregorian)
        #expect(crash.date == noon.date)

        // Nothing about where things are on the Mac.
        let text = ProblemReport.crash(crash, earlier: 0).text
        #expect(!text.contains("/Users") && !text.contains("/Applications"))
    }

    @Test("Messages recorded with the crash are kept, with names hidden; an exception's own stack wins")
    func messagesAndExceptions() throws {
        let crash = try #require(parseCrashReport(ips(
            asi: ["libswiftCore.dylib": ["ScoreSort/SplitModel.swift:120: Fatal error: Index out of range"],
                  "CoreFoundation": ["*** Couldn't open “Jane Citizen – Flute.pdf”"]],
            exceptionBacktrace: true)))
        #expect(crash.messages == ["*** Couldn't open “[name]”", "ScoreSort/SplitModel.swift:120: Fatal error: Index out of range"])
        #expect(crash.stackTitle == "The uncaught exception")
        #expect(crash.frames == ["0  CoreFoundation  objc_exception_throw + 60"])
    }

    @Test("Not a ScoreSort crash, a debug build's, or not a crash file: nothing to offer")
    func notOffered() throws {
        #expect(parseCrashReport(ips(bugType: "288")) == nil)          // a hang's stackshot
        #expect(parseCrashReport(ips(bundle: "com.example.Other")) == nil)
        #expect(parseCrashReport("not a crash file") == nil)
        #expect(parseCrashReport("{}\n{") == nil)
        #expect(try #require(parseCrashReport(ips(debug: true))).isDebugBuild)
    }

    @Test("Only crashes since the last look are offered, newest first; with no last look, none")
    func offeredSinceLastLook() throws {
        let fm = FileManager.default
        let reports = temporaryFolder("crashes")
        let retired = reports.appendingPathComponent("Retired")
        try fm.createDirectory(at: retired, withIntermediateDirectories: true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func write(_ name: String, in folder: URL, at date: Date, _ text: String) throws {
            let url = folder.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try write("ScoreSort-2026-12-01-100000.ips", in: retired, at: start - 60, ips())
        try write("ScoreSort-2026-12-16-165251.ips", in: retired, at: start + 10, ips(frames: 4))
        try write("ScoreSort-2026-12-16-170000.ips", in: reports, at: start + 20, ips(frames: 5))
        try write("ScoreSort-2026-12-16-170500.ips", in: reports, at: start + 30, ips(debug: true))     // Xcode's
        try write("Other-2026-12-16-170000.ips", in: reports, at: start + 40, ips())
        try write("ScoreSort-2026-12-16-170100.diag", in: reports, at: start + 40, ips())

        #expect(crashReportToOffer(since: nil, folders: [reports, retired])?.report == nil)           // first launch
        let found = try #require(crashReportToOffer(since: start, folders: [reports, retired]))
        #expect(found.report.frames.count == 5)       // the newest
        #expect(found.earlier == 1)
        #expect(crashReportToOffer(since: start + 100, folders: [reports, retired])?.report == nil)   // already offered
    }

    @Test("The stack is short: where it stopped, then only ScoreSort's own frames")
    func shortStack() throws {
        let crash = try #require(parseCrashReport(ips(frames: 30)))
        #expect(crash.frames == [
            "0  CoreFoundation  __CFCheckCFInfoPACSignature + 4",
            "1  Foundation  -[NSUserDefaults(NSUserDefaults) addSuiteNamed:] + 56",
            "2  ScoreSort  static ScoreSortEntry.runAsCommandNotApp() + 2856 (Entry.swift:66)",
            "3  ScoreSort  0x" + String(403540, radix: 16),
            "4  CoreFoundation  start", "5  CoreFoundation  start",
            "…", "10  ScoreSort  SplitModel.load(from:) + 10",
            "…", "20  ScoreSort  SplitModel.load(from:) + 20",
        ])
        // The build ID only when ScoreSort's frames are bare addresses (a released build).
        #expect(crash.binaryUUID == "ae3072d5-e061-34fe-a9af-b11dc413720b")
        #expect(try #require(parseCrashReport(ips(namesKept: true))).binaryUUID == nil)
    }

    @Test("The crash report fits an email by leaving out the outermost frames, and says so")
    func emailLength() throws {
        let crash = try #require(parseCrashReport(ips(frames: 30)))
        let report = ProblemReport.crash(crash, earlier: 2)
        #expect(report.text.contains("crashed 2 other times"))
        #expect(report.text.count < ProblemReport.emailReportLength)
        let short = report.text(maxLength: report.text.count - 1)
        #expect(short.count < report.text.count)
        #expect(short.contains("0  CoreFoundation  __CFCheckCFInfoPACSignature + 4"))
        #expect(short.contains("left out to keep this short"))

        let url = try #require(report.emailURL).absoluteString
        #expect(url.hasPrefix("mailto:scoresort@benperche.com?subject=Crash%20report%3A%20ScoreSort%201.11.0%20%28build%2016%29&body="))
        #expect(url.contains("What%20were%20you%20doing%20when%20ScoreSort%20quit"))
    }
}
