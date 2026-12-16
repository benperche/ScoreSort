//
//  CombineManagerTests.swift
//  ScoreSortTests
//
//  `CombineManager`: the file list, copies, output, bookmarks and blank pages.
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Combine Manager
// Tests for CombineManager — the model behind the Combine tab.
// Most tests construct CombineFile values directly and assign them to manager.files,
// so they don't need real PDF files on disk.
//
// Note: createCombinedPDF is tested below. The method uses a completion callback
// for result reporting so tests can capture results without any UI interaction.

@Suite("Combine Manager")
struct CombineManagerTests {

    // MARK: Helpers

    // Create a CombineFile without going through addFiles — lets us control
    // pageCount and copies directly without needing a real PDF on disk.
    func makeFile(name: String, pageCount: Int, copies: Int = 1) -> CombineFile {
        CombineFile(url: URL(fileURLWithPath: "/dev/null"), name: name, pageCount: pageCount, copies: copies)
    }

    // MARK: - Computed properties

    @Test func totalFilesCountsCopies() {
        let manager = CombineManager()
        manager.files = [
            makeFile(name: "A.pdf", pageCount: 4, copies: 2),
            makeFile(name: "B.pdf", pageCount: 2, copies: 3),
        ]
        #expect(manager.totalFiles == 5)
    }

    @Test func totalPagesMultipliesPageCountByCopies() {
        let manager = CombineManager()
        manager.files = [
            makeFile(name: "A.pdf", pageCount: 4, copies: 2),  // 8
            makeFile(name: "B.pdf", pageCount: 3, copies: 1),  // 3
        ]
        #expect(manager.totalPages == 11)
    }

    @Test func emptyManagerHasZeroTotals() {
        let manager = CombineManager()
        #expect(manager.totalFiles == 0)
        #expect(manager.totalPages == 0)
    }

    // MARK: - addFiles

    @Test func addFilesPopulatesListAndTotals() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url = tempDir.appendingPathComponent("Test.pdf")
        writePDF(pages: 4, to: url)

        let manager = CombineManager()
        manager.addFiles(urls: [url], undoManager: nil)

        #expect(manager.files.count == 1)
        #expect(manager.files.first?.pageCount == 4)
        #expect(manager.totalPages == 4)
        #expect(manager.totalFiles == 1)
    }

    @Test func addFilesIgnoresNonPDFURLs() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // A plain text file — PDFDocument(url:) will return nil and it should be skipped
        let url = tempDir.appendingPathComponent("notes.txt")
        try "hello".write(to: url, atomically: true, encoding: .utf8)

        let manager = CombineManager()
        manager.addFiles(urls: [url], undoManager: nil)

        #expect(manager.files.isEmpty)
    }

    // MARK: - removeFiles

    @Test func removeFilesByID() {
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 2)
        let b = makeFile(name: "B.pdf", pageCount: 3)
        let c = makeFile(name: "C.pdf", pageCount: 1)
        manager.files = [a, b, c]

        manager.removeFiles(ids: [b.id], undoManager: nil)

        #expect(manager.files.count == 2)
        #expect(manager.files.map(\.name) == ["A.pdf", "C.pdf"])
    }

    @Test func removeAllFiles() {
        let manager = CombineManager()
        manager.files = [makeFile(name: "A.pdf", pageCount: 2), makeFile(name: "B.pdf", pageCount: 3)]
        manager.clearAll(undoManager: nil)
        #expect(manager.files.isEmpty)
    }

    // MARK: - updateCopies

    @Test func updateCopiesChangesTotalPages() {
        let manager = CombineManager()
        let file = makeFile(name: "A.pdf", pageCount: 4, copies: 1)
        manager.files = [file]

        manager.updateCopies(for: file.id, copies: 3, undoManager: nil)

        #expect(manager.files.first?.copies == 3)
        #expect(manager.totalPages == 12)
    }

    @Test func updateCopiesBelowOneClampedToOne() {
        let manager = CombineManager()
        let file = makeFile(name: "A.pdf", pageCount: 4, copies: 2)
        manager.files = [file]

        manager.updateCopies(for: file.id, copies: 0, undoManager: nil)

        #expect(manager.files.first?.copies == 1)
    }

    // MARK: - moveUp / moveDown

    @Test func moveUpShiftsFileEarlier() {
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 1)
        let b = makeFile(name: "B.pdf", pageCount: 1)
        let c = makeFile(name: "C.pdf", pageCount: 1)
        manager.files = [a, b, c]

        manager.moveUp(ids: [c.id], undoManager: nil)

        #expect(manager.files.map(\.name) == ["A.pdf", "C.pdf", "B.pdf"])
    }

    @Test func moveUpFirstFileIsNoOp() {
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 1)
        let b = makeFile(name: "B.pdf", pageCount: 1)
        manager.files = [a, b]

        manager.moveUp(ids: [a.id], undoManager: nil)

        #expect(manager.files.map(\.name) == ["A.pdf", "B.pdf"])
    }

    @Test func moveDownShiftsFileLater() {
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 1)
        let b = makeFile(name: "B.pdf", pageCount: 1)
        let c = makeFile(name: "C.pdf", pageCount: 1)
        manager.files = [a, b, c]

        manager.moveDown(ids: [a.id], undoManager: nil)

        #expect(manager.files.map(\.name) == ["B.pdf", "A.pdf", "C.pdf"])
    }

    @Test func moveDownLastFileIsNoOp() {
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 1)
        let b = makeFile(name: "B.pdf", pageCount: 1)
        manager.files = [a, b]

        manager.moveDown(ids: [b.id], undoManager: nil)

        #expect(manager.files.map(\.name) == ["A.pdf", "B.pdf"])
    }

    @Test func moveUpAdjacentSelectionMovesAsBlock() {
        // B and C are both selected — they should move together, not pass through each other
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 1)
        let b = makeFile(name: "B.pdf", pageCount: 1)
        let c = makeFile(name: "C.pdf", pageCount: 1)
        let d = makeFile(name: "D.pdf", pageCount: 1)
        manager.files = [a, b, c, d]

        manager.moveUp(ids: [b.id, c.id], undoManager: nil)

        #expect(manager.files.map(\.name) == ["B.pdf", "C.pdf", "A.pdf", "D.pdf"])
    }

    @Test func moveDownAdjacentSelectionMovesAsBlock() {
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 1)
        let b = makeFile(name: "B.pdf", pageCount: 1)
        let c = makeFile(name: "C.pdf", pageCount: 1)
        let d = makeFile(name: "D.pdf", pageCount: 1)
        manager.files = [a, b, c, d]

        manager.moveDown(ids: [b.id, c.id], undoManager: nil)

        #expect(manager.files.map(\.name) == ["A.pdf", "D.pdf", "B.pdf", "C.pdf"])
    }

    // MARK: - createCombinedPDF

    @Test func createCombinedPDFOutputPageCountMatchesTotals() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let urlA = tempDir.appendingPathComponent("A.pdf")
        let urlB = tempDir.appendingPathComponent("B.pdf")
        writePDF(pages: 3, to: urlA)
        writePDF(pages: 2, to: urlB)

        let manager = CombineManager()
        manager.addFiles(urls: [urlA, urlB], undoManager: nil)

        let outURL = tempDir.appendingPathComponent("combined.pdf")
        var resultTitle = ""
        manager.createCombinedPDF(to: outURL, options: CombineOutputOptions()) { title, _, _ in
            resultTitle = title
        }

        let result = try #require(PDFDocument(url: outURL))
        #expect(result.pageCount == 5)
        #expect(resultTitle == "PDF Created Successfully")
    }

    @Test func createCombinedPDFInsertsBlanksAfterOddPageFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 3-page file (odd) → should get a blank appended; 2-page file (even) → no blank
        let urlA = tempDir.appendingPathComponent("A.pdf")
        let urlB = tempDir.appendingPathComponent("B.pdf")
        writePDF(pages: 3, to: urlA)
        writePDF(pages: 2, to: urlB)

        let manager = CombineManager()
        manager.addFiles(urls: [urlA, urlB], undoManager: nil)

        let outURL = tempDir.appendingPathComponent("combined_blank.pdf")
        manager.createCombinedPDF(to: outURL, options: CombineOutputOptions(addBlankPages: true)) { _, _, _ in }

        // 3 pages + 1 blank + 2 pages = 6
        let result = try #require(PDFDocument(url: outURL))
        #expect(result.pageCount == 6)
    }

    @Test func createCombinedPDFRespectsMultipleCopies() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url = tempDir.appendingPathComponent("A.pdf")
        writePDF(pages: 4, to: url)

        let manager = CombineManager()
        manager.addFiles(urls: [url], undoManager: nil)
        manager.updateCopies(for: manager.files[0].id, copies: 3, undoManager: nil)

        let outURL = tempDir.appendingPathComponent("combined_copies.pdf")
        manager.createCombinedPDF(to: outURL, options: CombineOutputOptions()) { _, _, _ in }

        // 4 pages × 3 copies = 12
        let result = try #require(PDFDocument(url: outURL))
        #expect(result.pageCount == 12)
    }
}

// MARK: - Combine Manager — bookmarks and blank pages
// Extends CombineManagerTests with coverage for the newer features.

@Suite("Combine Manager – bookmarks and blank pages")
struct CombineManagerBookmarkTests {

    var tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    func makeFile(name: String, pageCount: Int, copies: Int = 1) -> CombineFile {
        CombineFile(url: URL(fileURLWithPath: "/dev/null"), name: name, pageCount: pageCount, copies: copies)
    }

    @Test func combinedPDFHasOutlineWithOneEntryPerFile() throws {
        let urlA = tempDir.appendingPathComponent("Flute.pdf")
        let urlB = tempDir.appendingPathComponent("Oboe.pdf")
        writePDF(pages: 2, to: urlA)
        writePDF(pages: 3, to: urlB)

        let manager = CombineManager()
        manager.addFiles(urls: [urlA, urlB], undoManager: nil)

        let outURL = tempDir.appendingPathComponent("combined.pdf")
        manager.createCombinedPDF(to: outURL, options: CombineOutputOptions()) { _, _, _ in }

        let result = try #require(PDFDocument(url: outURL))
        let root = try #require(result.outlineRoot)
        #expect(root.numberOfChildren == 2)
        #expect(root.child(at: 0)?.label == "Flute")
        #expect(root.child(at: 1)?.label == "Oboe")
    }

    @Test func multiCopyBookmarksAreLabelledWithFraction() throws {
        let url = tempDir.appendingPathComponent("Flute.pdf")
        writePDF(pages: 2, to: url)

        let manager = CombineManager()
        manager.addFiles(urls: [url], undoManager: nil)
        manager.updateCopies(for: manager.files[0].id, copies: 3, undoManager: nil)

        let outURL = tempDir.appendingPathComponent("copies.pdf")
        manager.createCombinedPDF(to: outURL, options: CombineOutputOptions()) { _, _, _ in }

        let result = try #require(PDFDocument(url: outURL))
        let root = try #require(result.outlineRoot)
        #expect(root.numberOfChildren == 3)
        #expect(root.child(at: 0)?.label == "Flute 1/3")
        #expect(root.child(at: 1)?.label == "Flute 2/3")
        #expect(root.child(at: 2)?.label == "Flute 3/3")
    }

    @Test func blankPageEntryIsNotBookmarked() throws {
        let url = tempDir.appendingPathComponent("Flute.pdf")
        writePDF(pages: 2, to: url)

        let manager = CombineManager()
        manager.addFiles(urls: [url], undoManager: nil)
        manager.addBlankPage(after: [], undoManager: nil)

        let outURL = tempDir.appendingPathComponent("with_blank.pdf")
        manager.createCombinedPDF(to: outURL, options: CombineOutputOptions()) { _, _, _ in }

        let result = try #require(PDFDocument(url: outURL))
        #expect(result.pageCount == 3)
        let root = try #require(result.outlineRoot)
        // Only the real file gets a bookmark, not the blank page
        #expect(root.numberOfChildren == 1)
        #expect(root.child(at: 0)?.label == "Flute")
    }

    @Test func addBlankPageAppendsToEndWhenNothingSelected() {
        let manager = CombineManager()
        manager.files = [makeFile(name: "A.pdf", pageCount: 2),
                         makeFile(name: "B.pdf", pageCount: 2)]
        manager.addBlankPage(after: [], undoManager: nil)
        #expect(manager.files.count == 3)
        #expect(manager.files.last?.isBlankPage == true)
    }

    @Test func addBlankPageInsertsAfterSelectedFile() {
        let manager = CombineManager()
        let a = makeFile(name: "A.pdf", pageCount: 2)
        let b = makeFile(name: "B.pdf", pageCount: 2)
        let c = makeFile(name: "C.pdf", pageCount: 2)
        manager.files = [a, b, c]
        manager.addBlankPage(after: [a.id], undoManager: nil)
        #expect(manager.files.count == 4)
        #expect(manager.files[1].isBlankPage == true)
        #expect(manager.files[2].name == "B.pdf")
    }
}
