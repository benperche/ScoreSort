//
//  StampLogicTests.swift
//  ScoreSortTests
//
//  Tests for the stamping logic: anchor placement maths and the flattener that burns
//  the stamp into page content. The drawing itself isn't asserted pixel-by-pixel — what
//  matters is that pages survive, keep their visual size (including rotated and
//  A3-cropped pages), and that only the requested pages are touched.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

/// A4 portrait page with real bounds, so crop/media boxes are meaningful.
private func a4Page(rotation: Int = 0) -> PDFPage {
    let page = PDFPage()
    let box = CGRect(x: 0, y: 0, width: 595, height: 842)
    page.setBounds(box, for: .mediaBox)
    page.setBounds(box, for: .cropBox)
    page.rotation = rotation
    return page
}

private func document(pages: [PDFPage]) -> PDFDocument {
    let doc = PDFDocument()
    for (i, page) in pages.enumerated() { doc.insert(page, at: i) }
    return doc
}

private func testStamp(anchor: StampAnchor = .topRight,
                       margin: Double = 24,
                       border: Bool = true) -> Stamp {
    Stamp(name: "Test", text: "Example School Band",
          anchor: anchor, margin: margin, hasBorder: border)
}

private func testJob(_ scope: StampScope) -> StampJob {
    StampJob(stamp: testStamp(), scope: scope)
}

// MARK: - Placement

@Suite("Stamp placement")
struct StampPlacementTests {

    private let pageBox = CGRect(x: 0, y: 0, width: 595, height: 842)
    private let textSize = CGSize(width: 120, height: 14)

    @Test("every anchor places the stamp inside the page")
    func allAnchorsStayInsidePage() {
        for anchor in StampAnchor.allCases {
            let rect = stampRect(for: testStamp(anchor: anchor), textSize: textSize, in: pageBox)
            #expect(pageBox.contains(rect), "\(anchor) fell outside the page: \(rect)")
        }
    }

    @Test("top anchors sit at the top edge, bottom anchors at the bottom")
    func verticalPlacement() {
        let margin: Double = 24
        let top = stampRect(for: testStamp(anchor: .topLeft, margin: margin), textSize: textSize, in: pageBox)
        let bottom = stampRect(for: testStamp(anchor: .bottomLeft, margin: margin), textSize: textSize, in: pageBox)
        // PDF user space is y-up, so "top" means near maxY.
        #expect(abs(top.maxY - (pageBox.maxY - margin)) < 0.01)
        #expect(abs(bottom.minY - (pageBox.minY + margin)) < 0.01)
        #expect(top.minY > bottom.maxY)
    }

    @Test("left / right / centre anchors respect the margin")
    func horizontalPlacement() {
        let margin: Double = 30
        let left = stampRect(for: testStamp(anchor: .middleLeft, margin: margin), textSize: textSize, in: pageBox)
        let right = stampRect(for: testStamp(anchor: .middleRight, margin: margin), textSize: textSize, in: pageBox)
        let centre = stampRect(for: testStamp(anchor: .centre, margin: margin), textSize: textSize, in: pageBox)
        #expect(abs(left.minX - (pageBox.minX + margin)) < 0.01)
        #expect(abs(right.maxX - (pageBox.maxX - margin)) < 0.01)
        #expect(abs(centre.midX - pageBox.midX) < 0.01)
    }

    @Test("centre anchor is vertically centred")
    func centreIsCentred() {
        let rect = stampRect(for: testStamp(anchor: .centre), textSize: textSize, in: pageBox)
        #expect(abs(rect.midY - pageBox.midY) < 0.01)
    }

    @Test("the border adds padding around the text")
    func borderAddsPadding() {
        let withBorder = stampRect(for: testStamp(border: true), textSize: textSize, in: pageBox)
        let without = stampRect(for: testStamp(border: false), textSize: textSize, in: pageBox)
        #expect(withBorder.width == textSize.width + stampPaddingH * 2)
        #expect(withBorder.height == textSize.height + stampPaddingV * 2)
        #expect(without.size == textSize)
    }

    @Test("placement is relative to a non-zero page origin")
    func honoursPageOrigin() {
        let offsetBox = CGRect(x: 100, y: 50, width: 400, height: 600)
        let rect = stampRect(for: testStamp(anchor: .bottomLeft, margin: 10),
                             textSize: textSize, in: offsetBox)
        #expect(abs(rect.minX - 110) < 0.01)
        #expect(abs(rect.minY - 60) < 0.01)
    }
}

// MARK: - Free positioning (drag)

@Suite("Stamp free positioning")
struct StampFreePositionTests {

    private let pageBox = CGRect(x: 0, y: 0, width: 595, height: 842)
    private let textSize = CGSize(width: 120, height: 14)

    @Test("a mid-page fraction lands proportionally along the available travel")
    func fractionMapsToTravel() {
        var stamp = testStamp(margin: 20)
        stamp.positionX = 0.25
        stamp.positionY = 0.75
        let box = stampBoxSize(for: stamp, textSize: textSize)
        let travel = stampTravel(for: stamp, boxSize: box, in: pageBox)
        let rect = stampRect(for: stamp, textSize: textSize, in: pageBox)
        #expect(abs(rect.minX - (20 + travel.width * 0.25)) < 0.01)
        #expect(abs(rect.minY - (20 + travel.height * 0.75)) < 0.01)
    }

    @Test("fractions outside 0…1 are clamped onto the page")
    func clampsOutOfRangeFractions() {
        var stamp = testStamp(margin: 20)
        stamp.positionX = 4
        stamp.positionY = -2
        let rect = stampRect(for: stamp, textSize: textSize, in: pageBox)
        #expect(pageBox.contains(rect))
        #expect(abs(rect.maxX - (pageBox.maxX - 20)) < 0.01)
        #expect(abs(rect.minY - (pageBox.minY + 20)) < 0.01)
    }

    @Test("margin bounds the travel, so it also bounds a drag")
    func marginBoundsTravel() {
        let box = stampBoxSize(for: testStamp(), textSize: textSize)
        let tight = stampTravel(for: testStamp(margin: 100), boxSize: box, in: pageBox)
        let loose = stampTravel(for: testStamp(margin: 10), boxSize: box, in: pageBox)
        #expect(tight.width < loose.width)
        #expect(tight.height < loose.height)
    }

    @Test("a stamp wider than the page still starts at the margin rather than off-page")
    func oversizedStampHasNoTravel() {
        let huge = CGSize(width: 2000, height: 14)
        let stamp = testStamp(margin: 20)
        let travel = stampTravel(for: stamp, boxSize: stampBoxSize(for: stamp, textSize: huge), in: pageBox)
        #expect(travel.width == 0)
        let rect = stampRect(for: stamp, textSize: huge, in: pageBox)
        #expect(abs(rect.minX - 20) < 0.01)
    }

    @Test("presets round-trip through move(to:) and matches(_:)")
    func presetsRoundTrip() {
        for anchor in StampAnchor.allCases {
            var stamp = testStamp()
            stamp.move(to: anchor)
            #expect(stamp.matches(anchor))
            // Only that one preset should report a match (each has a distinct position).
            let others = StampAnchor.allCases.filter { $0 != anchor && stamp.matches($0) }
            #expect(others.isEmpty)
        }
    }

    @Test("a dragged stamp matches no preset")
    func draggedStampMatchesNoPreset() {
        var stamp = testStamp()
        stamp.positionX = 0.42
        stamp.positionY = 0.17
        #expect(StampAnchor.allCases.allSatisfy { !stamp.matches($0) })
    }
}

// MARK: - Persistence

@Suite("Stamp coding")
struct StampCodingTests {

    @Test("a stamp survives an encode / decode round trip")
    func roundTrip() throws {
        var stamp = testStamp(margin: 18)
        stamp.positionX = 0.3
        stamp.positionY = 0.6
        stamp.text = "Two\nLines"
        stamp.colourHex = "#123456"
        stamp.fontSize = 16

        let data = try JSONEncoder().encode(stamp)
        let decoded = try JSONDecoder().decode(Stamp.self, from: data)
        #expect(decoded == stamp)
    }

    @Test("a pre-drag stamp with an anchor migrates to the matching position")
    func migratesLegacyAnchor() throws {
        // Shape written by the first stamping build: an `anchor` string, no positions,
        // and a `scope` field that has since moved to StampJob.
        let json = """
        {"id":"\(UUID().uuidString)","name":"Old","text":"Example School Band",
         "anchor":"bottomLeft","margin":30,"fontFamily":"Helvetica","isBold":true,
         "isItalic":false,"fontSize":12,"colourHex":"#000000","hasBorder":true,
         "scope":"everyPage"}
        """
        let decoded = try JSONDecoder().decode(Stamp.self, from: Data(json.utf8))
        #expect(decoded.matches(.bottomLeft))
        #expect(decoded.margin == 30)
        #expect(decoded.name == "Old")
    }

    @Test("missing fields fall back to defaults rather than failing to decode")
    func toleratesMissingFields() throws {
        let decoded = try JSONDecoder().decode(Stamp.self, from: Data(#"{"text":"Hi"}"#.utf8))
        #expect(decoded.text == "Hi")
        #expect(decoded.margin == 24)
        #expect(decoded.fontFamily == "Helvetica")
        #expect(decoded.matches(.topRight))   // default position
    }
}

// MARK: - Scope

@Suite("Stamp scope")
struct StampScopeTests {

    @Test("every-page scope covers the whole document")
    func everyPage() {
        let indices = testJob(.everyPage).pageIndices(pageCount: 5, partFirstPages: [0, 2])
        #expect(indices == Set(0..<5))
    }

    @Test("first-page scope uses the part start pages")
    func firstPageOfEachPart() {
        let indices = testJob(.firstPageOfEachPart).pageIndices(pageCount: 6, partFirstPages: [0, 2, 4])
        #expect(indices == Set([0, 2, 4]))
    }

    @Test("out-of-range part pages are ignored")
    func dropsOutOfRangePages() {
        let indices = testJob(.firstPageOfEachPart).pageIndices(pageCount: 3, partFirstPages: [0, 5, -1])
        #expect(indices == Set([0]))
    }

    @Test("a blank stamp is not a drawable job")
    func blankJobIsNotDrawable() {
        var stamp = testStamp()
        stamp.text = " "
        #expect(StampJob(stamp: stamp, scope: .everyPage).isDrawable == false)
        #expect(testJob(.everyPage).isDrawable)
    }
}

// MARK: - applyingStamp (the call-site helper)

@Suite("applyingStamp")
struct ApplyingStampTests {

    @Test("a nil job returns the same document untouched")
    func nilJobIsPassThrough() throws {
        let doc = document(pages: [a4Page(), a4Page()])
        let result = try applyingStamp(nil, to: doc, partFirstPages: [0])
        #expect(result === doc)
    }

    @Test("a blank stamp returns the same document untouched")
    func blankJobIsPassThrough() throws {
        let doc = document(pages: [a4Page()])
        var stamp = testStamp()
        stamp.text = ""
        let result = try applyingStamp(StampJob(stamp: stamp, scope: .everyPage),
                                   to: doc, partFirstPages: [0])
        #expect(result === doc)
    }

    @Test("a drawable job returns a new document with the same page count")
    func drawableJobStamps() throws {
        let doc = document(pages: [a4Page(), a4Page(), a4Page()])
        let result = try applyingStamp(testJob(.firstPageOfEachPart), to: doc, partFirstPages: [0, 2])
        #expect(result !== doc)
        #expect(result.pageCount == 3)
    }

    @Test("a drawable job that can't be applied throws instead of returning the unstamped document")
    func failedStampThrows() {
        #expect(throws: StampFailedError.self) {
            try applyingStamp(testJob(.everyPage), to: PDFDocument(), partFirstPages: [0])
        }
    }

    @Test("a blank job on an empty document still passes through")
    func blankJobOnEmptyDocument() throws {
        var stamp = testStamp()
        stamp.text = ""
        let doc = PDFDocument()
        #expect(try applyingStamp(StampJob(stamp: stamp, scope: .everyPage), to: doc, partFirstPages: [0]) === doc)
    }
}

// MARK: - A stamp that fails is reported, not saved unstamped

/// Forces the flatten to fail (a document with no pages, or a password-protected PDF): every caller must report it
/// through its own error path instead of saving (and announcing) an unstamped file.
@Suite("Failed stamping is reported")
@MainActor
struct FailedStampReportingTests {
    private let job = StampJob(stamp: testStamp(), scope: .everyPage)

    @Test("CombineManager reports it (Create PDF and Preview; Print shares the check) and saves nothing")
    func combine() {
        let manager = CombineManager()   // no files: the built document is empty
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        var result = (title: "", message: "", isError: false)
        manager.createCombinedPDF(to: out, options: CombineOutputOptions(), stampJob: job) { result = ($0, $1, $2) }
        #expect(result.isError)
        #expect(result.title == "Couldn’t Stamp the Parts")
        #expect(result.message == StampFailedError().localizedDescription)
        #expect(!FileManager.default.fileExists(atPath: out.path))

        var previewTitle = ""
        manager.openInPreview(options: CombineOutputOptions(), stampJob: job) { title, _, _ in previewTitle = title }
        #expect(previewTitle == "Couldn’t Stamp the Parts")
    }

    @Test("The stamp command reports the file as a problem and writes nothing for it")
    func stampCommand() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let outDir = dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        // A password-protected PDF: it opens (locked), but its pages can't be flattened.
        let source = dir.appendingPathComponent("Locked.pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let protection: [CFString: Any] = [kCGPDFContextUserPassword: "secret", kCGPDFContextOwnerPassword: "owner"]
        let ctx = try #require(CGContext(source as CFURL, mediaBox: &box, protection as CFDictionary))
        ctx.beginPDFPage(nil); ctx.endPDFPage(); ctx.closePDF()
        try #require(PDFDocument(url: source)?.isLocked == true, "the fixture must open, so the stamp is what fails")

        let result = try ScoreSortCLI.runStamp(files: [source], stamp: "Test", scope: .everyPage,
                                               out: outDir.path, dryRun: false, overwrite: false, job: job)
        #expect(result.exitCode == 1)
        let problems = try #require(result.json["problems"] as? [String])
        #expect(problems.count == 1)
        #expect(problems.first?.contains("couldn’t put the stamp on the pages") == true)
        #expect(result.text.hasPrefix("Stamped 0 of 1 file "), "it must not claim the file was stamped")
        #expect(!FileManager.default.fileExists(atPath: outDir.appendingPathComponent("Locked.pdf").path))
    }
}

// MARK: - Flattening

@Suite("Stamp flattening")
struct StampFlatteningTests {

    @Test("stamping preserves the page count")
    func preservesPageCount() {
        let doc = document(pages: [a4Page(), a4Page(), a4Page()])
        let stamped = stampedDocument(doc, stamp: testStamp(), pageIndices: [0, 1, 2])
        #expect(stamped?.pageCount == 3)
    }

    @Test("stamping only some pages still returns every page")
    func partialStampKeepsAllPages() {
        let doc = document(pages: [a4Page(), a4Page(), a4Page(), a4Page()])
        let stamped = stampedDocument(doc, stamp: testStamp(), pageIndices: [0, 2])
        #expect(stamped?.pageCount == 4)
    }

    @Test("an empty stamp produces nothing to write")
    func blankTextIsRejected() {
        let doc = document(pages: [a4Page()])
        var stamp = testStamp()
        stamp.text = "   \n "
        #expect(stampedDocument(doc, stamp: stamp, pageIndices: [0]) == nil)
        #expect(stamp.isDrawable == false)
    }

    @Test("an empty document produces nothing")
    func emptyDocumentIsRejected() {
        #expect(stampedDocument(PDFDocument(), stamp: testStamp(), pageIndices: [0]) == nil)
    }

    @Test("the stamped document survives a write / reload round trip")
    func survivesRoundTrip() throws {
        let doc = document(pages: [a4Page(), a4Page()])
        let stamped = try #require(stampedDocument(doc, stamp: testStamp(), pageIndices: [0]))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stamp-roundtrip-\(UUID().uuidString).pdf")
        #expect(stamped.write(to: url))
        defer { try? FileManager.default.removeItem(at: url) }

        let reloaded = try #require(PDFDocument(url: url))
        #expect(reloaded.pageCount == 2)
        let bounds = try #require(reloaded.page(at: 0)?.bounds(for: .mediaBox))
        #expect(abs(bounds.width - 595) < 1)
        #expect(abs(bounds.height - 842) < 1)
    }

    @Test("a 90°-rotated page comes out at its visual size")
    func rotatedPageKeepsVisualSize() throws {
        // Portrait page with a 90° rotation flag reads as landscape on screen; the stamped
        // output bakes that in, so the page itself must be landscape.
        let doc = document(pages: [a4Page(rotation: 90)])
        let stamped = try #require(stampedDocument(doc, stamp: testStamp(), pageIndices: [0]))
        let bounds = try #require(stamped.page(at: 0)?.bounds(for: .mediaBox))
        #expect(bounds.width > bounds.height)
        #expect(abs(bounds.width - 842) < 1)
        #expect(abs(bounds.height - 595) < 1)
    }

    @Test("an A3-split page keeps its cropped half, not the whole sheet")
    func cropBoxWins() throws {
        // Mirrors what splitA3Pages leaves behind: a media box covering the full A3 sheet
        // with the crop box limited to one half. The stamped page must be the half.
        let page = PDFPage()
        let full = CGRect(x: 0, y: 0, width: 1190, height: 842)
        let half = CGRect(x: 0, y: 0, width: 595, height: 842)
        page.setBounds(full, for: .mediaBox)
        page.setBounds(half, for: .cropBox)

        let stamped = try #require(stampedDocument(document(pages: [page]),
                                                  stamp: testStamp(), pageIndices: [0]))
        let bounds = try #require(stamped.page(at: 0)?.bounds(for: .mediaBox))
        #expect(abs(bounds.width - 595) < 1)
        #expect(abs(bounds.height - 842) < 1)
    }
}

// MARK: - Colour round trip

@Suite("Stamp colour parsing")
struct StampColourTests {

    @Test("hex parses and re-serialises unchanged")
    func roundTrip() {
        for hex in ["#000000", "#FFFFFF", "#3366CC"] {
            #expect(hexString(from: nsColor(fromHex: hex)) == hex)
        }
    }

    @Test("a leading hash is optional")
    func hashOptional() {
        #expect(hexString(from: nsColor(fromHex: "3366CC")) == "#3366CC")
    }

    @Test("unparseable input falls back to black")
    func fallsBackToBlack() {
        #expect(hexString(from: nsColor(fromHex: "not a colour")) == "#000000")
        #expect(hexString(from: nsColor(fromHex: "#12345")) == "#000000")
    }
}

// MARK: - Folder expansion (shared with the Combine tab's drop handling)

@Suite("File expansion")
struct ExpandToFilesTests {

    /// Builds a temp tree:  root/a.pdf, root/b.PDF, root/notes.txt, root/sub/c.pdf
    private func makeTree() throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("stamp-expand-\(UUID().uuidString)")
        let sub = root.appendingPathComponent("sub")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        for name in ["a.pdf", "b.PDF", "notes.txt"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        try Data("x".utf8).write(to: sub.appendingPathComponent("c.pdf"))
        return root
    }

    @Test("a folder expands recursively to its PDFs, name-sorted")
    func expandsFolderRecursively() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let found = expandToFiles([root], extensions: ["pdf"])
        #expect(found.map { $0.lastPathComponent } == ["a.pdf", "b.PDF", "c.pdf"])
    }

    @Test("the extension match is case-insensitive and filters everything else out")
    func filtersByExtension() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfs = expandToFiles([root], extensions: ["pdf"])
        #expect(pdfs.allSatisfy { $0.pathExtension.lowercased() == "pdf" })
        #expect(expandToFiles([root], extensions: ["txt"]).count == 1)
    }

    @Test("plain files pass through and missing paths are ignored")
    func handlesFilesAndMissingPaths() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("a.pdf")
        let missing = root.appendingPathComponent("nope.pdf")
        #expect(expandToFiles([file], extensions: ["pdf"]) == [file])
        #expect(expandToFiles([missing], extensions: ["pdf"]).isEmpty)
        #expect(expandToFiles([], extensions: ["pdf"]).isEmpty)
    }

    @Test("a mixed drop of a file and a folder is combined and sorted")
    func mixesFilesAndFolders() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let found = expandToFiles([root.appendingPathComponent("sub"),
                                   root.appendingPathComponent("a.pdf")],
                                  extensions: ["pdf"])
        #expect(found.map { $0.lastPathComponent } == ["a.pdf", "c.pdf"])
    }
}

// MARK: - Rich text

@Suite("Stamp rich text")
struct StampRichTextTests {

    /// "Plain " + bold "Bold" + red italic "Italic", the shape the editor produces.
    private func mixedAttributedString() -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(string: "Plain ", attributes: [
            .font: NSFont(name: "Helvetica", size: 12)!,
            .foregroundColor: NSColor.black]))
        result.append(NSAttributedString(string: "Bold", attributes: [
            .font: NSFont(name: "Helvetica-Bold", size: 12)!,
            .foregroundColor: NSColor.black]))
        result.append(NSAttributedString(string: "Italic", attributes: [
            .font: NSFont(name: "Helvetica-Oblique", size: 14)!,
            .foregroundColor: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)]))
        return result
    }

    private func fontRuns(_ attributed: NSAttributedString) -> [(name: String, size: Double, text: String)] {
        var runs: [(String, Double, String)] = []
        attributed.enumerateAttribute(.font, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            let font = value as! NSFont
            runs.append((font.fontName, Double(font.pointSize),
                         (attributed.string as NSString).substring(with: range)))
        }
        return runs
    }

    @Test("RTF round trips the per-run fonts and colours")
    func rtfRoundTrip() throws {
        let data = try #require(stampRTFData(from: mixedAttributedString()))
        let stamp = Stamp(name: "Mixed", text: "Plain BoldItalic", richTextData: data)
        let decoded = try #require(stampRichText(stamp))

        let runs = fontRuns(decoded)
        #expect(runs.count == 3)
        #expect(runs[0].name == "Helvetica")
        #expect(runs[1].name == "Helvetica-Bold")
        #expect(runs[2].name == "Helvetica-Oblique")
        #expect(runs[2].size == 14)   // the per-run size survives, not just the traits
    }

    @Test("rich text wins over the plain text and base attributes")
    func richTextTakesPrecedence() throws {
        let data = try #require(stampRTFData(from: mixedAttributedString()))
        var stamp = Stamp(name: "Mixed", text: "Plain BoldItalic", richTextData: data)
        stamp.isBold = false          // base attributes say "not bold"…
        stamp.fontSize = 30           // …and 30 pt

        let drawn = stampAttributedString(stamp)
        let runs = fontRuns(drawn)
        // …but the rich runs are what get drawn.
        #expect(runs.contains { $0.name == "Helvetica-Bold" })
        #expect(runs.allSatisfy { $0.size != 30 })
    }

    @Test("applying alignment doesn't flatten the per-run styling")
    func alignmentPreservesRuns() throws {
        let data = try #require(stampRTFData(from: mixedAttributedString()))
        var stamp = Stamp(name: "Mixed", text: "Plain BoldItalic", richTextData: data)
        stamp.alignment = .right

        let drawn = stampAttributedString(stamp)
        #expect(fontRuns(drawn).count == 3)
        let para = drawn.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(para?.alignment == .right)
        // The colour of the last run must also survive.
        let colour = drawn.attribute(.foregroundColor, at: drawn.length - 1,
                                     effectiveRange: nil) as? NSColor
        #expect(colour?.usingColorSpace(.sRGB)?.redComponent ?? 0 > 0.9)
    }

    @Test("without rich text the base attributes are used")
    func fallsBackToBaseAttributes() {
        var stamp = testStamp()
        stamp.richTextData = nil
        stamp.isBold = true
        stamp.fontSize = 20

        let drawn = stampAttributedString(stamp)
        let runs = fontRuns(drawn)
        #expect(runs.count == 1)
        #expect(runs[0].size == 20)
        #expect(NSFontManager.shared.traits(of: NSFont(name: runs[0].name, size: 20)!)
            .contains(.boldFontMask))
    }

    @Test("empty rich text falls back rather than drawing nothing")
    func emptyRichTextIsIgnored() throws {
        let empty = try #require(stampRTFData(from: NSAttributedString(string: "")))
        var stamp = testStamp()
        stamp.richTextData = empty
        #expect(stampRichText(stamp) == nil)
        #expect(stampAttributedString(stamp).string == stamp.text)
    }

    @Test("rich text survives the stamp's own encode / decode")
    func survivesStampCoding() throws {
        let data = try #require(stampRTFData(from: mixedAttributedString()))
        let stamp = Stamp(name: "Mixed", text: "Plain BoldItalic", richTextData: data)
        let coded = try JSONDecoder().decode(Stamp.self, from: try JSONEncoder().encode(stamp))
        #expect(coded.richTextData == data)
        #expect(fontRuns(try #require(stampRichText(coded))).count == 3)
    }
}

// MARK: - Text alignment

@Suite("Stamp text alignment")
struct StampAlignmentTests {

    @Test("the stored alignment is what gets drawn, whatever the position")
    func alignmentIsStoredNotDerived() {
        for alignment in StampTextAlignment.allCases {
            var stamp = testStamp()
            stamp.alignment = alignment
            // Move the stamp across the page: alignment must not follow it.
            for x in [0.0, 0.5, 1.0] {
                stamp.positionX = x
                let para = stampAttributedString(stamp)
                    .attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
                #expect(para?.alignment == alignment.nsAlignment)
            }
        }
    }

    @Test("a stamp saved before the control existed keeps the look it had")
    func migratesFromPosition() throws {
        // Old shape: no `alignment` key. Alignment used to be inferred from positionX.
        func decode(positionX: Double) throws -> Stamp {
            let json = #"{"name":"Old","text":"Two\nLines","positionX":\#(positionX),"positionY":0.5}"#
            return try JSONDecoder().decode(Stamp.self, from: Data(json.utf8))
        }
        #expect(try decode(positionX: 0).alignment == .left)
        #expect(try decode(positionX: 0.5).alignment == .centre)
        #expect(try decode(positionX: 1).alignment == .right)
    }

    @Test("an explicit alignment survives coding")
    func survivesCoding() throws {
        var stamp = testStamp()
        stamp.alignment = .left
        stamp.positionX = 1      // a position that would once have forced .right
        let coded = try JSONDecoder().decode(Stamp.self, from: try JSONEncoder().encode(stamp))
        #expect(coded.alignment == .left)
    }
}

// MARK: - Toolbar label

@Suite("Stamp button label")
struct ShortenedStampNameTests {

    @Test("a short name is left alone")
    func shortNameUnchanged() {
        #expect(shortenedStampName("School Band") == "School Band")
        #expect(shortenedStampName("") == "")
    }

    @Test("a long name is trimmed to the limit with an ellipsis")
    func longNameTruncated() {
        let result = shortenedStampName("Hornsby North Public School Concert Band", limit: 18)
        #expect(result.hasSuffix("…"))
        #expect(result.count <= 18)
    }

    @Test("no stranded space before the ellipsis")
    func trimsTrailingSpace() {
        // The cut lands mid-gap: "Hornsby North Publ" → cut at 17 = "Hornsby North Pub".
        #expect(shortenedStampName("Hornsby North Pub School", limit: 15) == "Hornsby North…")
    }

    @Test("a name exactly at the limit isn't touched")
    func boundaryIsInclusive() {
        let name = String(repeating: "a", count: 18)
        #expect(shortenedStampName(name, limit: 18) == name)
        #expect(shortenedStampName(name + "b", limit: 18).hasSuffix("…"))
    }
}

// MARK: - Formatter button state

@MainActor
@Suite("Stamp formatter state")
struct StampFormatterStateTests {

    /// "Plain " + bold "Bold" in a live rich text view, wired to a formatter.
    private func makeEditor() -> (NSTextView, StampTextFormatter) {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        textView.isRichText = true
        let content = NSMutableAttributedString(string: "Plain ", attributes: [
            .font: NSFont(name: "Helvetica", size: 12)!])
        content.append(NSAttributedString(string: "Bold", attributes: [
            .font: NSFont(name: "Helvetica-Bold", size: 12)!]))
        textView.textStorage?.setAttributedString(content)

        let formatter = StampTextFormatter()
        formatter.textView = textView
        return (textView, formatter)
    }

    @Test("a selection of only bold text lights the button")
    func boldSelectionIsLit() {
        let (textView, formatter) = makeEditor()
        textView.setSelectedRange(NSRange(location: 6, length: 4))   // "Bold"
        formatter.refreshState()
        #expect(formatter.isBold)
    }

    @Test("a selection of only plain text doesn't")
    func plainSelectionIsUnlit() {
        let (textView, formatter) = makeEditor()
        textView.setSelectedRange(NSRange(location: 0, length: 5))   // "Plain"
        formatter.refreshState()
        #expect(formatter.isBold == false)
    }

    @Test("a mixed selection reads as off, so clicking bolds all of it")
    func mixedSelectionIsUnlit() {
        let (textView, formatter) = makeEditor()
        textView.setSelectedRange(NSRange(location: 0, length: 10))  // the lot
        formatter.refreshState()
        #expect(formatter.isBold == false)

        formatter.toggleBold()
        #expect(formatter.isBold)
    }

    @Test("no editor means no state, so the Format menu disables itself")
    func unavailableWithoutEditor() {
        let formatter = StampTextFormatter()
        formatter.refreshState()
        #expect(formatter.isAvailable == false)
        #expect(formatter.isBold == false)
    }
}

// MARK: - Static preview compositing (Split tab)

@Suite("Stamp image compositing")
struct ImageWithStampTests {

    private func whiteImage(width: Int = 200, height: Int = 300) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        return image
    }

    /// Samples a pixel at a *point* coordinate. Two things to know: `NSBitmapImageRep` is
    /// top-left origin (y grows downwards), and a `lockFocus`-backed image is 2× on a Retina
    /// display — so points have to be scaled to pixels or you sample the wrong quarter.
    private func pixel(_ image: NSImage, x: Int, y: Int) -> NSColor? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              image.size.width > 0, image.size.height > 0 else { return nil }
        let scaleX = Double(rep.pixelsWide) / Double(image.size.width)
        let scaleY = Double(rep.pixelsHigh) / Double(image.size.height)
        return rep.colorAt(x: Int(Double(x) * scaleX), y: Int(Double(y) * scaleY))?
            .usingColorSpace(.deviceRGB)
    }

    @Test("the stamped copy keeps the original's size")
    func preservesSize() {
        let image = whiteImage()
        let stamped = imageWithStamp(image, stamp: testStamp())
        #expect(stamped.size == image.size)
    }

    @Test("the stamp is drawn in the corner it was placed in, and nowhere else")
    func drawsInTheRightCorner() throws {
        var stamp = testStamp(margin: 10)
        stamp.text = "Test"
        stamp.move(to: .topRight)

        let stamped = imageWithStamp(whiteImage(), stamp: stamp)
        // Top-right region: something was drawn (the border box at least).
        var foundInk = false
        for x in 120..<195 where !foundInk {
            for y in 5..<45 {
                if let colour = pixel(stamped, x: x, y: y), colour.brightnessComponent < 0.5 {
                    foundInk = true
                    break
                }
            }
        }
        #expect(foundInk, "nothing was drawn in the top-right corner")

        // Bottom-left stays untouched.
        let bottomLeft = try #require(pixel(stamped, x: 20, y: 280))
        #expect(bottomLeft.brightnessComponent > 0.9)
    }

    @Test("a blank stamp leaves the image alone")
    func blankStampIsAPassThrough() {
        var stamp = testStamp()
        stamp.text = "  "
        let image = whiteImage()
        #expect(imageWithStamp(image, stamp: stamp) === image)
    }
}

// MARK: - Images as pages

@Suite("Image paging")
struct ImagePagesTests {

    /// Writes a solid-colour PNG (optionally landscape) to a temp file.
    private func writePNG(width: Int, height: Int) throws -> URL {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()

        // Kept as separate statements: #require can't be nested inside another #require.
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let data = try #require(rep.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stamp-image-\(UUID().uuidString).png")
        try data.write(to: url)
        return url
    }

    @Test("an image becomes a single A4 page, turned to its shape (#39)")
    func imageBecomesA4Page() throws {
        for (width, height, pageWidth, pageHeight) in [(600, 800, 595.0, 842.0), (800, 600, 842.0, 595.0)] {
            let url = try writePNG(width: width, height: height)
            defer { try? FileManager.default.removeItem(at: url) }

            let doc = try #require(pdfDocument(forFileAt: url))
            #expect(doc.pageCount == 1)
            let bounds = try #require(doc.page(at: 0)?.bounds(for: .mediaBox))
            #expect(abs(bounds.width - pageWidth) < 1)
            #expect(abs(bounds.height - pageHeight) < 1)
        }
    }

    @Test("image pages carry a pageRef, so previews and the flattener can draw them")
    func imagePagesHaveAPageRef() throws {
        let url = try writePNG(width: 400, height: 400)
        defer { try? FileManager.default.removeItem(at: url) }

        // Worth pinning down: the preview renderer and the flattener both go through Core
        // Graphics and draw a blank sheet for a page without one.
        #expect(pdfPages(fromImageAt: url).first?.pageRef != nil)
        let doc = try #require(pdfDocument(forFileAt: url))
        #expect(doc.page(at: 0)?.pageRef != nil)
    }

    @Test("an image document stamps like any other")
    func imageDocumentCanBeStamped() throws {
        let url = try writePNG(width: 600, height: 800)
        defer { try? FileManager.default.removeItem(at: url) }

        let doc = try #require(pdfDocument(forFileAt: url))
        let stamped = try #require(stampedDocument(doc, stamp: testStamp(), pageIndices: [0]))
        #expect(stamped.pageCount == 1)
    }

    @Test("a PDF still loads as itself")
    func pdfLoadsDirectly() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stamp-pdf-\(UUID().uuidString).pdf")
        writePDF(pages: 3, to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(pdfDocument(forFileAt: url)?.pageCount == 3)
    }

    @Test("unsupported files load as nothing")
    func unsupportedFileIsNil() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stamp-junk-\(UUID().uuidString).txt")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(pdfDocument(forFileAt: url) == nil)
    }

    @Test("the pageable set is the PDF plus every supported image")
    func extensionSets() {
        #expect(pageableFileExtensions.contains("pdf"))
        #expect(supportedImageExtensions.isSubset(of: pageableFileExtensions))
        #expect(supportedImageExtensions.contains("heic"))
        #expect(pageableFileExtensions.count == supportedImageExtensions.count + 1)
    }
}

// MARK: - Preset ↔ stamp association

@Suite("Preset stamp link")
struct PresetStampLinkTests {

    @Test("a preset with no stamp round-trips as nil")
    func noStampRoundTrips() throws {
        let preset = EnsemblePreset(name: "Concert Band", parts: [PresetPart(name: "Flute", copies: 4)])
        #expect(preset.stampId == nil)
        let coded = try JSONDecoder().decode(EnsemblePreset.self,
                                             from: try JSONEncoder().encode(preset))
        #expect(coded.stampId == nil)
    }

    @Test("a linked stamp survives coding")
    func linkedStampRoundTrips() throws {
        let stamp = Stamp(name: "Hornsby North", text: "Property of Hornsby North")
        var preset = EnsemblePreset(name: "Concert Band", parts: [])
        preset.stampId = stamp.id

        let coded = try JSONDecoder().decode(EnsemblePreset.self,
                                             from: try JSONEncoder().encode(preset))
        #expect(coded.stampId == stamp.id)
    }

    @Test("presets saved before the link existed still decode")
    func legacyPresetDecodes() throws {
        // ensemble-presets.json as written by earlier versions: no stampId key at all.
        let json = """
        {"id":"\(UUID().uuidString)","name":"Old Band",
         "parts":[{"id":"\(UUID().uuidString)","name":"Flute","copies":4}]}
        """
        let preset = try JSONDecoder().decode(EnsemblePreset.self, from: Data(json.utf8))
        #expect(preset.name == "Old Band")
        #expect(preset.stampId == nil)
        #expect(preset.parts.count == 1)
    }
}

// MARK: - Date placeholders

@Suite("Stamp date tokens")
struct StampDateTokenTests {

    /// 14 March 2026, so day-first and month-first can't be confused with each other.
    private let sample = Date(timeIntervalSince1970: 1_773_446_400)

    private func plain(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11)])
    }

    @Test("day first is the default, and it is not the American order")
    func australianByDefault() {
        #expect(StampDateFormat.dayFirst.format(sample) == "14/03/2026")
        #expect(StampDateFormat.monthFirst.format(sample) == "03/14/2026")
        #expect(StampDateFormat.dayFirst.format(sample) != StampDateFormat.monthFirst.format(sample))
    }

    @Test("the other formats read as expected")
    func otherFormats() {
        #expect(StampDateFormat.longForm.format(sample) == "14 March 2026")
        #expect(StampDateFormat.iso.format(sample) == "2026-03-14")
    }

    @Test("{date} and {year} are replaced")
    func replacesTokens() {
        let result = resolvingStampTokens(plain("Copied {date} · © {year}"),
                                          date: sample, format: .dayFirst)
        #expect(result.string == "Copied 14/03/2026 · © 2026")
    }

    @Test("a token repeated in one stamp is replaced everywhere")
    func replacesEveryOccurrence() {
        let result = resolvingStampTokens(plain("{date} — {date}"), date: sample, format: .iso)
        #expect(result.string == "2026-03-14 — 2026-03-14")
    }

    @Test("the token's formatting carries onto the date")
    func keepsRunFormatting() throws {
        let text = NSMutableAttributedString(string: "Copied ", attributes: [
            .font: NSFont(name: "Helvetica", size: 12)!])
        text.append(NSAttributedString(string: "{date}", attributes: [
            .font: NSFont(name: "Helvetica-Bold", size: 12)!]))

        let result = resolvingStampTokens(text, date: sample, format: .dayFirst)
        #expect(result.string == "Copied 14/03/2026")
        // The date inherits the bold run the placeholder sat in.
        let dateFont = try #require(result.attribute(.font, at: result.length - 1,
                                                     effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: dateFont).contains(.boldFontMask))
    }

    @Test("text with no tokens is untouched")
    func noTokensIsAPassThrough() {
        let result = resolvingStampTokens(plain("Property of the Music Dept"),
                                          date: sample, format: .dayFirst)
        #expect(result.string == "Property of the Music Dept")
    }

    @Test("a stamp resolves its tokens when drawn")
    func stampAttributedStringResolves() {
        var stamp = testStamp()
        stamp.text = "Copied {date}"
        stamp.richTextData = nil
        let drawn = stampAttributedString(stamp, date: sample, dateFormat: .dayFirst)
        #expect(drawn.string == "Copied 14/03/2026")
    }

    @Test("token detection drives the format control")
    func detectsTokens() {
        #expect(stampUsesTokens("Copied {date}"))
        #expect(stampUsesTokens("© {YEAR}"))          // case-insensitive
        #expect(stampUsesTokens("Property of XYZ") == false)
    }
}
