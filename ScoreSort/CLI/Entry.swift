//
//  Entry.swift
//  ScoreSort
//
//  The executable's entry point. A recognised command (`ScoreSort info …`, `ScoreSort mcp`)
//  runs headless and exits; anything else — a normal launch from Finder or Xcode, which
//  passes its own `-NS…` arguments — starts the app.
//
//  Branching here, before the SwiftUI app starts, means a command never touches the app's
//  launch side effects: Sparkle's launch count, the welcome tour, the window, or the
//  instrument-orders file rewrite.
//

import Foundation
import SwiftUI

@main
enum ScoreSortEntry {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        // Tests run inside the app as their host; never let them take the command path.
        let underTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !underTests && ScoreSortCLI.isCommandLineInvocation(arguments) {
            runAsCommandNotApp()
            exit(ScoreSortCLI.main(arguments))
        }
        ScoreSortApp.main()
    }

    /// The ScoreSort app bundle: `Bundle.main`, except in a command, which stops being the
    /// app (`runAsCommandNotApp`) but still reads the app's version from here.
    nonisolated(unsafe) static var appBundle: Bundle = .main

    /// The app's bundle identifier, whose settings a command reads.
    static let appIdentifier = "benperche.ScoreSort"

    /// Stops a command's process from passing as the ScoreSort app (#38).
    ///
    /// Opening a PDF with PDFKit registers the process with Launch Services as an
    /// application (`PDFDocument` → AppKit → `GetCurrentProcess` → `_RegisterApplication`),
    /// under its main bundle. Normally that's harmless: the process belongs to the app that
    /// started it. But Claude starts its MCP servers as processes responsible for themselves
    /// (its `disclaimer` helper), so `ScoreSort mcp` registered as a running **ScoreSort** —
    /// windowless, with no event loop. macOS then sent every open of ScoreSort (Dock, Finder,
    /// Open With) to it, and they failed (error -600, no window) for as long as Claude ran.
    ///
    /// So a command restarts itself once (`execv`, same process, same arguments and stdio)
    /// with Core Foundation's idea of the executable, `CFProcessPath`, outside
    /// `Contents/MacOS`. It has to be in the environment at launch: Core Foundation reads it
    /// as it loads, before `main` (setting it here instead was measured not to work). The
    /// process then has no app bundle to register as. It keeps the app's settings by reading
    /// the app's defaults domain as a suite (a command never writes settings), and its version
    /// from `appBundle`. If the restart fails, the command still runs, as before.
    static func runAsCommandNotApp() {
        guard let executable = executableURL(),
              let appURL = appBundleURL(forExecutable: executable) else { return }
        let restarted = getenv(commandMarker) != nil
        if !restarted {
            setenv("CFProcessPath", commandProcessPath, 1)
            setenv(commandMarker, "1", 1)          // restart once, never in a loop
            execv(executable.path, CommandLine.unsafeArgv)
        }
        // Nothing this command starts should inherit these.
        unsetenv("CFProcessPath")
        unsetenv(commandMarker)
        // The restart failed: still the app, reading its own settings. Carry on as before.
        guard restarted, Bundle.main.bundleIdentifier != appIdentifier,
              let app = Bundle(url: appURL) else { return }
        appBundle = app
        UserDefaults.standard.addSuite(named: app.bundleIdentifier ?? appIdentifier)
    }

    /// What a restarted command tells Core Foundation its executable is: any file that exists
    /// (a missing one leaves no main bundle at all, and Foundation crashes reading it) and
    /// isn't in an app bundle. `/usr/bin/true` is part of macOS, protected and always there.
    /// Only Core Foundation's idea of the main bundle changes; the process, its code signature
    /// (which macOS's privacy permissions go by) and what it runs stay ScoreSort's.
    private static let commandProcessPath = "/usr/bin/true"

    /// Set in the environment of a command that has restarted itself as a non-app process.
    private static let commandMarker = "SCORESORT_COMMAND_PROCESS"

    /// The app bundle an executable is the main program of (`X.app/Contents/MacOS/ScoreSort`
    /// → `X.app`), or nil for one that isn't (a command built some other way never passes as
    /// the app, so has nothing to do).
    nonisolated static func appBundleURL(forExecutable executable: URL) -> URL? {
        let macOS = executable.deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
              app.pathExtension == "app" else { return nil }
        return app
    }

    /// This process's executable, symlinks resolved, read from dyld rather than `Bundle.main`
    /// (which would fix the main bundle before `runAsCommandNotApp` can move it).
    private static func executableURL() -> URL? {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
    }
}
