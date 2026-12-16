//
//  FileUtilityTests.swift
//  ScoreSortTests
//
//  File helpers: filename validation, read-only locations, the output folder, which files
//  can be renamed (`Logic/FileUtilities.swift`).
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Filename Validation
// Tests for pdfFilenameError(for:) — the shared validation used in the Split tab
// to catch characters that are illegal in macOS filenames.

@Suite("Filename Validation")
struct FilenameValidationTests {

    @Test func validFilenameReturnsNil() {
        #expect(pdfFilenameError(for: "Symphony No 5") == nil)
    }

    @Test func emptyStringReturnsNil() {
        // Empty suffix is allowed — the app auto-numbers in that case
        #expect(pdfFilenameError(for: "") == nil)
    }

    @Test func slashIsIllegal() {
        #expect(pdfFilenameError(for: "path/name") != nil)
    }

    @Test func colonIsIllegal() {
        #expect(pdfFilenameError(for: "name:thing") != nil)
    }

    @Test func backslashIsIllegal() {
        #expect(pdfFilenameError(for: "name\\thing") != nil)
    }

    @Test func nullCharacterIsIllegal() {
        #expect(pdfFilenameError(for: "name\0thing") != nil)
    }

    @Test func spacesAndNumbersAreAllowed() {
        #expect(pdfFilenameError(for: "Flute 1") == nil)
    }

    @Test func hyphenAndDotAreAllowed() {
        #expect(pdfFilenameError(for: "Mvt. 1 - Allegro") == nil)
    }
}

// MARK: - Read-only location detection (rename permission failures)

@Suite("Read-only location detection")
struct ReadOnlyLocationTests {

    /// Creates a temp directory, runs the body with it, then restores write perms and removes it.
    private func withTempDir(_ body: (URL) -> Void) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scoresort-ro-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        body(dir)
    }

    @Test("Writable folder yields no non-writable parents")
    func writableFolderIsAllowed() {
        withTempDir { dir in
            let files = (0..<3).map { dir.appendingPathComponent("file\($0).pdf") }
            #expect(nonWritableParentDirectories(of: files).isEmpty)
        }
    }

    @Test("Read-only folder is flagged, deduplicated to one entry")
    func readOnlyFolderIsFlagged() {
        withTempDir { dir in
            try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
            let files = (0..<3).map { dir.appendingPathComponent("file\($0).pdf") }
            let flagged = nonWritableParentDirectories(of: files)
            #expect(flagged.count == 1)
            #expect(flagged.first?.path == dir.path)
        }
    }

    @Test("isFilePermissionError true for write-no-permission Cocoa error")
    func detectsCocoaPermissionError() {
        let err = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        #expect(isFilePermissionError(err))
    }

    @Test("isFilePermissionError true for POSIX EACCES / EROFS")
    func detectsPOSIXPermissionError() {
        #expect(isFilePermissionError(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
        #expect(isFilePermissionError(NSError(domain: NSPOSIXErrorDomain, code: Int(EROFS))))
    }

    @Test("isFilePermissionError true when POSIX error is nested under a Cocoa error")
    func detectsUnderlyingPOSIXError() {
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let wrapper = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                              userInfo: [NSUnderlyingErrorKey: underlying])
        #expect(isFilePermissionError(wrapper))
    }

    @Test("isFilePermissionError false for a name-collision error")
    func ignoresNonPermissionError() {
        let err = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteFileExistsError)
        #expect(!isFilePermissionError(err))
    }

    @Test("Read-only message names the folder and mentions cloud providers")
    func messageIsActionable() {
        let msg = readOnlyLocationMessage(folderName: "The Moon at Midnight Charts")
        #expect(msg.contains("The Moon at Midnight Charts"))
        #expect(msg.contains("Dropbox"))
        #expect(msg.contains("Documents"))
    }

    @Test("Read-only message falls back gracefully when folder name is nil")
    func messageHandlesNilFolder() {
        let msg = readOnlyLocationMessage(folderName: nil)
        #expect(msg.contains("this location"))
    }
}

// MARK: - Output dialog default directory

@Suite("Output directory default")
struct OutputDirectoryTests {

    @Test("Returns the parent folder of the source file")
    func returnsParentFolder() {
        let src = URL(fileURLWithPath: "/Users/x/Scores/The Moon at Midnight/Full Score.pdf")
        // Compare paths, not URLs: deletingLastPathComponent() yields a directory URL with
        // a trailing slash, which isn't == a URL(fileURLWithPath:) of the same folder.
        #expect(outputDirectory(forSourceFile: src)?.path == "/Users/x/Scores/The Moon at Midnight")
    }

    @Test("Nil source yields nil (panel keeps its default)")
    func nilSourceYieldsNil() {
        #expect(outputDirectory(forSourceFile: nil) == nil)
    }
}

// MARK: - Renamable file types
// The Score Order Sorter renames PDFs and image scans; detection is filename-based.

@Suite("Renamable file types")
struct RenamableFileTests {

    @Test func acceptsPDF() {
        #expect(isRenamableFile(URL(fileURLWithPath: "/x/score.pdf")))
    }

    @Test func acceptsImages() {
        for ext in ["jpg", "jpeg", "png", "tif", "tiff", "heic", "bmp", "gif"] {
            #expect(isRenamableFile(URL(fileURLWithPath: "/x/scan.\(ext)")), "\(ext) should be renamable")
        }
    }

    @Test func isCaseInsensitive() {
        #expect(isRenamableFile(URL(fileURLWithPath: "/x/SCAN.PDF")))
        #expect(isRenamableFile(URL(fileURLWithPath: "/x/Photo.JPG")))
    }

    @Test func rejectsNonMedia() {
        for ext in ["txt", "doc", "mp3", "zip"] {
            #expect(!isRenamableFile(URL(fileURLWithPath: "/x/file.\(ext)")), "\(ext) should not be renamable")
        }
        #expect(!isRenamableFile(URL(fileURLWithPath: "/x/noextension")))
    }
}
