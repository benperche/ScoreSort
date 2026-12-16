//
//  SplitLogicTests.swift
//  ScoreSortTests
//
//  Split maths: split points, sizes, bookmark names and sizes, A3 detection and splitting
//  (`Logic/SplitLogic.swift`).
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Split Logic
// Tests for the two pure functions that power the Split tab's file-division model.
// fileSizes is a [Int] where each element is the page count of one output file.
// e.g. [4] = one 4-page file; [2, 2] = two 2-page files.

@Suite("Split Logic – toggleSplit")
struct ToggleSplitTests {

    @Test func splitMidFileDividesItInTwo() {
        // [4] split at page 2 → [2, 2]
        let result = toggleSplit(in: [4], at: 2)
        #expect(result == [2, 2])
    }

    @Test func splitAtBoundaryMergesFiles() {
        // [2, 2] with toggle at page 2 (the start of the second file) → [4]
        let result = toggleSplit(in: [2, 2], at: 2)
        #expect(result == [4])
    }

    @Test func splitAtPageZeroIsNoOp() {
        // Page 0 is the very start of the document — no merge is possible before it
        let result = toggleSplit(in: [4], at: 0)
        #expect(result == [4])
    }

    @Test func splitAtFirstPageOfFirstFileIsNoOp() {
        // Can't merge file 0 with the file before it — there isn't one
        let result = toggleSplit(in: [2, 2], at: 0)
        #expect(result == [2, 2])
    }

    @Test func splitInMiddleOfMultiFileDocument() {
        // [2, 4, 2] split at page 4 (inside the second file, local offset 2) → [2, 2, 2, 2]
        let result = toggleSplit(in: [2, 4, 2], at: 4)
        #expect(result == [2, 2, 2, 2])
    }

    @Test func mergeMiddleBoundaryInMultiFileDocument() {
        // [2, 2, 2, 2] toggle at page 4 (start of third file) → [2, 4, 2]
        let result = toggleSplit(in: [2, 2, 2, 2], at: 4)
        #expect(result == [2, 4, 2])
    }

    @Test func emptyArrayIsUnchanged() {
        let result = toggleSplit(in: [], at: 1)
        #expect(result == [])
    }

    @Test func splitAtLastPageProducesTrailingOnePage() {
        // [4] split at page 3 → [3, 1]
        let result = toggleSplit(in: [4], at: 3)
        #expect(result == [3, 1])
    }

    @Test func splitAtPageOneProducesLeadingOnePage() {
        // [4] split at page 1 → [1, 3]
        let result = toggleSplit(in: [4], at: 1)
        #expect(result == [1, 3])
    }
}

@Suite("Split Logic – splitSizes")
struct SplitSizesTests {

    @Test func evenDivision() {
        // 8 pages at stride 2 → four 2-page files
        #expect(splitSizes(totalPages: 8, stride: 2) == [2, 2, 2, 2])
    }

    @Test func unevenDivisionLastChunkTakesRemainder() {
        // 7 pages at stride 2 → [2, 2, 2, 1]
        #expect(splitSizes(totalPages: 7, stride: 2) == [2, 2, 2, 1])
    }

    @Test func strideLargerThanTotalPages() {
        // stride > total → single file with all pages
        #expect(splitSizes(totalPages: 3, stride: 10) == [3])
    }

    @Test func strideEqualsTotal() {
        #expect(splitSizes(totalPages: 4, stride: 4) == [4])
    }

    @Test func zeroPagesReturnsEmpty() {
        #expect(splitSizes(totalPages: 0, stride: 2) == [])
    }

    @Test func strideLargerChunk() {
        // 10 pages at stride 4 → [4, 4, 2]
        #expect(splitSizes(totalPages: 10, stride: 4) == [4, 4, 2])
    }
}

// MARK: - extractSplitNames
// Tests for the pure function that parses ScoreSort-formatted bookmark labels
// ("NN - Piecename - Partname") into a shared base name and per-file suffixes.

@Suite("extractSplitNames")
struct ExtractSplitNamesTests {

    @Test func parsesWellFormedLabels() throws {
        let labels = ["01 - Symphony 5 - Flute", "02 - Symphony 5 - Oboe"]
        let result = try #require(extractSplitNames(from: labels))
        #expect(result.baseName == "Symphony 5")
        #expect(result.suffixes == ["Flute", "Oboe"])
    }

    @Test func returnsNilForNonNumericPrefix() {
        let labels = ["Score - Symphony 5 - Flute"]
        #expect(extractSplitNames(from: labels) == nil)
    }

    @Test func returnsNilForFewerThanThreeParts() {
        let labels = ["01 - Symphony 5"]
        #expect(extractSplitNames(from: labels) == nil)
    }

    @Test func returnsNilForInconsistentPieceNames() {
        let labels = ["01 - Symphony 5 - Flute", "02 - Concerto - Oboe"]
        #expect(extractSplitNames(from: labels) == nil)
    }

    @Test func handlesPartNameContainingHyphen() throws {
        // Part name itself contains " - "; should be preserved in the suffix
        let labels = ["01 - Piece - Horn - in F"]
        let result = try #require(extractSplitNames(from: labels))
        #expect(result.baseName == "Piece")
        #expect(result.suffixes == ["Horn - in F"])
    }

    @Test func returnsNilForEmptyInput() {
        #expect(extractSplitNames(from: []) == nil)
    }
}

// MARK: - splitSizesFromBookmarks
// Tests for the function that reads a PDF outline and converts it to a fileSizes array.

@Suite("splitSizesFromBookmarks")
struct SplitSizesFromBookmarksTests {

    /// Writes a PDF with bookmarks at the specified page indices to `url`.
    func writePDFWithBookmarks(pages: Int, bookmarks: [(label: String, page: Int)], to url: URL) {
        let doc = PDFDocument()
        for i in 0..<pages { doc.insert(PDFPage(), at: i) }
        let root = PDFOutline()
        for entry in bookmarks {
            guard let page = doc.page(at: entry.page) else { continue }
            let item = PDFOutline()
            item.label = entry.label
            item.destination = PDFDestination(page: page, at: .zero)
            root.insertChild(item, at: root.numberOfChildren)
        }
        doc.outlineRoot = root
        doc.write(to: url)
    }

    var tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    @Test func returnsCorrectSizesFromBookmarks() throws {
        let url = tempDir.appendingPathComponent("bookmarked.pdf")
        writePDFWithBookmarks(pages: 6,
                              bookmarks: [(label: "A", page: 0),
                                          (label: "B", page: 2),
                                          (label: "C", page: 4)],
                              to: url)
        let doc = try #require(PDFDocument(url: url))
        let result = try #require(splitSizesFromBookmarks(doc))
        #expect(result.sizes == [2, 2, 2])
        #expect(result.labels == ["A", "B", "C"])
    }

    @Test func returnsNilForDocumentWithNoOutline() throws {
        let url = tempDir.appendingPathComponent("no_outline.pdf")
        writePDF(pages: 4, to: url)
        let doc = try #require(PDFDocument(url: url))
        #expect(splitSizesFromBookmarks(doc) == nil)
    }

    @Test func returnsNilForSingleBookmarkAtPageZero() throws {
        // Only one section — not useful for splitting
        let url = tempDir.appendingPathComponent("one_bookmark.pdf")
        writePDFWithBookmarks(pages: 4,
                              bookmarks: [(label: "Only", page: 0)],
                              to: url)
        let doc = try #require(PDFDocument(url: url))
        #expect(splitSizesFromBookmarks(doc) == nil)
    }

    @Test func handlesBookmarksOutOfOrder() throws {
        // Bookmarks in reverse order in the outline — should still produce correct sizes
        let url = tempDir.appendingPathComponent("reversed.pdf")
        writePDFWithBookmarks(pages: 6,
                              bookmarks: [(label: "B", page: 3),
                                          (label: "A", page: 0)],
                              to: url)
        let doc = try #require(PDFDocument(url: url))
        let result = try #require(splitSizesFromBookmarks(doc))
        #expect(result.sizes == [3, 3])
        #expect(result.labels == ["A", "B"])
    }
}

// MARK: - A3 Landscape Detection

// Tests for isA3Landscape(_:) — the predicate that decides whether to offer splitting.

@Suite("A3 landscape detection")
struct A3LandscapeDetectionTests {

    /// Creates a PDFDocument whose pages all have the given media box dimensions.
    private func makeDoc(width: CGFloat, height: CGFloat, pages: Int = 1) -> PDFDocument {
        let doc = PDFDocument()
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        for i in 0..<pages {
            let p = PDFPage()
            p.setBounds(bounds, for: .mediaBox)
            doc.insert(p, at: i)
        }
        return doc
    }

    @Test("Empty document returns false")
    func emptyDocReturnsFalse() {
        #expect(isA3Landscape(PDFDocument()) == false)
    }

    @Test("Portrait page returns false")
    func portraitReturnsFalse() {
        // A4 portrait: 595 × 842
        #expect(isA3Landscape(makeDoc(width: 595, height: 842)) == false)
    }

    @Test("Square page returns false (not landscape)")
    func squareReturnsFalse() {
        #expect(isA3Landscape(makeDoc(width: 800, height: 800)) == false)
    }

    @Test("Landscape but too narrow (≤ 1000 pt) returns false")
    func tooNarrowReturnsFalse() {
        // A4 landscape: 842 × 595 — width is only 842, below the 1000 pt threshold
        #expect(isA3Landscape(makeDoc(width: 842, height: 595)) == false)
    }

    @Test("Landscape and too wide (≥ 1400 pt) returns false")
    func tooWideReturnsFalse() {
        #expect(isA3Landscape(makeDoc(width: 1500, height: 800)) == false)
    }

    @Test("A3 landscape dimensions return true")
    func a3LandscapeReturnsTrue() {
        // A3 landscape: ≈ 1191 × 842 pt
        #expect(isA3Landscape(makeDoc(width: 1191, height: 842)) == true)
    }

    @Test("Multi-page A3 document returns true")
    func multiPageA3ReturnsTrue() {
        #expect(isA3Landscape(makeDoc(width: 1191, height: 842, pages: 4)) == true)
    }

    @Test("Mixed-size document (first page A3, rest portrait) returns false")
    func mixedSizeReturnsFalse() {
        // isA3Landscape checks the first 3 pages; if any fails the check it returns false.
        let doc = PDFDocument()
        let a3 = PDFPage(); a3.setBounds(CGRect(x: 0, y: 0, width: 1191, height: 842), for: .mediaBox)
        let portrait = PDFPage(); portrait.setBounds(CGRect(x: 0, y: 0, width: 595, height: 842), for: .mediaBox)
        doc.insert(a3,      at: 0)
        doc.insert(portrait, at: 1)
        doc.insert(portrait, at: 2)
        #expect(isA3Landscape(doc) == false)
    }
}

// MARK: - A3 Page Splitting

// Tests for splitA3Pages(_:leftFirst:) — crop-box based splitting that produces
// two A4-width pages from each A3 landscape page without re-rendering.

@Suite("A3 page splitting")
struct A3PageSplittingTests {

    private let pageWidth:  CGFloat = 1200
    private let pageHeight: CGFloat = 800

    /// Creates a document with `count` pages of uniform A3-like dimensions.
    private func makeA3Doc(pages count: Int) -> PDFDocument {
        let doc = PDFDocument()
        let bounds = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        for i in 0..<count {
            let p = PDFPage()
            p.setBounds(bounds, for: .mediaBox)
            doc.insert(p, at: i)
        }
        return doc
    }

    @Test("Output page count is twice the input")
    func outputPageCountDoubled() {
        let result = splitA3Pages(makeA3Doc(pages: 3), leftFirst: true)
        #expect(result.pageCount == 6)
    }

    @Test("Each output page is half the original width")
    func outputPageIsHalfWidth() {
        let result = splitA3Pages(makeA3Doc(pages: 1), leftFirst: true)
        let p = result.page(at: 0)
        #expect(p?.bounds(for: .mediaBox).width == pageWidth / 2)
    }

    @Test("Output page height is unchanged")
    func outputPageHeightUnchanged() {
        let result = splitA3Pages(makeA3Doc(pages: 1), leftFirst: true)
        let p = result.page(at: 0)
        #expect(p?.bounds(for: .mediaBox).height == pageHeight)
    }

    @Test("Left-first: first output page starts at x=0")
    func leftFirstFirstPageStartsAtOrigin() {
        let result = splitA3Pages(makeA3Doc(pages: 1), leftFirst: true)
        let p = result.page(at: 0)
        #expect(p?.bounds(for: .mediaBox).minX == 0)
    }

    @Test("Left-first: second output page starts at x = halfWidth")
    func leftFirstSecondPageStartsAtHalf() {
        let result = splitA3Pages(makeA3Doc(pages: 1), leftFirst: true)
        let p = result.page(at: 1)
        #expect(p?.bounds(for: .mediaBox).minX == pageWidth / 2)
    }

    @Test("Right-first: first output page starts at x = halfWidth")
    func rightFirstFirstPageStartsAtHalf() {
        let result = splitA3Pages(makeA3Doc(pages: 1), leftFirst: false)
        let p = result.page(at: 0)
        #expect(p?.bounds(for: .mediaBox).minX == pageWidth / 2)
    }

    @Test("Right-first: second output page starts at x=0")
    func rightFirstSecondPageStartsAtOrigin() {
        let result = splitA3Pages(makeA3Doc(pages: 1), leftFirst: false)
        let p = result.page(at: 1)
        #expect(p?.bounds(for: .mediaBox).minX == 0)
    }

    @Test("MediaBox and CropBox are set to the same half-page rect")
    func mediaBoxMatchesCropBox() {
        let result = splitA3Pages(makeA3Doc(pages: 1), leftFirst: true)
        guard let p = result.page(at: 0) else { return }
        #expect(p.bounds(for: .mediaBox) == p.bounds(for: .cropBox))
    }

    @Test("Empty input document produces empty output")
    func emptyInputProducesEmptyOutput() {
        let result = splitA3Pages(PDFDocument(), leftFirst: true)
        #expect(result.pageCount == 0)
    }
}
