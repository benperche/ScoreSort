//
//  CommandIdentityTests.swift
//  ScoreSortTests
//
//  A command (`ScoreSort info …`, `ScoreSort mcp`) must never pass as the ScoreSort app
//  (#38): opening a PDF registers the process with Launch Services, and when Claude starts
//  the MCP server as a process responsible for itself, macOS then sent every open of
//  ScoreSort to that windowless helper. `ScoreSortEntry.runAsCommandNotApp` restarts a command
//  outside the app bundle's identity; these check it still behaves as the app's command line.
//

import Testing
import Foundation
import Darwin
@testable import ScoreSort

@Suite("Commands don't pass as the app (#38)")
struct CommandIdentityTests {

    @Test("Only the app's own main executable has an app bundle to leave")
    func appBundleOfExecutable() {
        let app = URL(fileURLWithPath: "/Applications/ScoreSort.app")
        #expect(ScoreSortEntry.appBundleURL(forExecutable: app.appendingPathComponent("Contents/MacOS/ScoreSort"))?.path == app.path)
        #expect(ScoreSortEntry.appBundleURL(forExecutable: URL(fileURLWithPath: "/usr/local/bin/ScoreSort")) == nil)
        #expect(ScoreSortEntry.appBundleURL(forExecutable: app.appendingPathComponent("Contents/Helpers/ScoreSort")) == nil)
        #expect(ScoreSortEntry.appBundleURL(forExecutable: URL(fileURLWithPath: "/tmp/ScoreSort/Contents/MacOS/ScoreSort")) == nil)
    }

    /// The real executable, in command mode: not the test host's environment, which would
    /// keep it out of command mode (as in `MCPServerTests`).
    private func command(_ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = try #require(Bundle.main.executableURL)
        process.arguments = arguments
        process.environment = commandEnvironment
        return process
    }

    private var commandEnvironment: [String: String] {
        ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("XCTest") && !$0.key.hasPrefix("DYLD") && !$0.key.hasPrefix("XCInject")
        }
    }

    @Test("After restarting, a command still reads PDFs and knows the app's version")
    func restartedCommandWorks() throws {
        let folder = temporaryFolder("identity")
        let file = folder.appendingPathComponent("Part.pdf")
        writeDrawnPDF(pages: 2, to: file)
        let process = try command(["info", file.path])
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(text.contains("Part.pdf — 2 pages"))

        let help = try command(["help"])
        let helpOutput = Pipe()
        help.standardOutput = helpOutput
        try help.run()
        let helpText = String(decoding: helpOutput.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        help.waitUntilExit()
        let version = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        #expect(helpText.hasPrefix("ScoreSort \(version) "))
    }

    /// Starts the real executable as a process **responsible for itself**, as Claude starts
    /// its MCP servers (its `disclaimer` helper does exactly this): the situation in which
    /// the bug happened. Without it, the process belongs to the test host and never shows.
    /// Output goes to `log`. Returns the process ID, or nil if macOS lacks the call.
    private func spawnResponsibleForItself(_ arguments: [String], log: URL) throws -> pid_t? {
        typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim")
        else { return nil }   // RTLD_DEFAULT
        let setDisclaim = unsafeBitCast(symbol, to: SetDisclaim.self)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        _ = setDisclaim(&attributes, 1)
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 1, log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        let executable = try #require(Bundle.main.executablePath)
        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = commandEnvironment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        try #require(result == 0, "posix_spawn failed: \(result)")
        return pid
    }

    @Test("Started as Claude starts it, a command that opens PDFs never registers as the app")
    func neverRegistersAsTheApp() throws {
        let folder = temporaryFolder("identity")
        let file = folder.appendingPathComponent("Long.pdf")
        writeDrawnPDF(pages: 400, to: file)
        let log = folder.appendingPathComponent("output.txt")
        let app = try #require(Bundle.main.bundleIdentifier)
        guard let pid = try spawnResponsibleForItself(
            ["preview", file.path, "--out", folder.appendingPathComponent("images").path], log: log) else { return }
        var registered = false
        var polls = 0
        var status: Int32 = 0
        while waitpid(pid, &status, WNOHANG) == 0 {
            registered = registered || processesRegistered(asApp: app).contains(pid)
            polls += 1
            Thread.sleep(forTimeInterval: 0.02)
        }
        let said = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        #expect(status == 0, "\(said)")
        #expect(polls > 3, "the command finished too quickly to watch")
        #expect(!registered, "the command registered as a running copy of the app")
    }

    /// The process IDs Launch Services lists as running copies of the app `bundleID`. A fixed
    /// command still shows in the list (PDFKit registers it), but with no bundle identifier and
    /// as background-only, so opens of the app never go to it; its `bundle path` line still
    /// names the app's folder, which is why this goes by `bundleID`.
    private func processesRegistered(asApp bundleID: String) -> Set<Int32> {
        let lsappinfo = Process()
        lsappinfo.executableURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
        lsappinfo.arguments = ["list"]
        let output = Pipe()
        lsappinfo.standardOutput = output
        lsappinfo.standardError = FileHandle.nullDevice
        guard (try? lsappinfo.run()) != nil else { return [] }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        lsappinfo.waitUntilExit()
        // One block per app, starting `N) "Name" ASN:…`; it holds `bundleID="…"` and `pid = N`.
        var found: Set<Int32> = []
        var isApp = false
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.range(of: #"^\d+\) "#, options: .regularExpression) != nil { isApp = false }
            if trimmed.hasPrefix("bundleID=") { isApp = trimmed == "bundleID=\"\(bundleID)\"" }
            if isApp, trimmed.hasPrefix("pid = "),
               let pid = Int32(trimmed.dropFirst(6).prefix { $0.isNumber }) {
                found.insert(pid)
            }
        }
        return found
    }
}
