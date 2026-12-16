//
//  LandscapeCombineTests.swift
//  ScoreSortTests
//
//  #39: landscape parts stay landscape through Combine. A PDF always kept its own pages; what
//  turned landscape into portrait was everything with no page of its own to follow — pictures,
//  blank pages — and Print, which chose the paper from the first page and never turned a page
//  to fit, so landscape parts after a portrait one printed shrunk on portrait paper.
//

import Testing
import Foundation
import AppKit
import PDFKit
import ImageIO
import UniformTypeIdentifiers
@testable import ScoreSort

private func near(_ a: CGSize, _ b: CGSize, _ tolerance: CGFloat = 1) -> Bool {
    abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
}

private let a4Landscape = CGSize(width: 842, height: 595)

/// A white picture `width` × `height` pixels with a black square in its top-left corner, saved
/// as a JPEG carrying `orientation` (how the camera says it's to be shown).
private func writePicture(width: Int, height: Int,
                          orientation: CGImagePropertyOrientation = .up) throws -> URL {
    let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setFillColor(gray: 0, alpha: 1)
    let side = min(width, height) / 5
    ctx.fill(CGRect(x: 0, y: height - side, width: side, height: side))   // top-left, as stored
    let image = try #require(ctx.makeImage())
    let url = temporaryFolder("landscape").appendingPathComponent("photo.jpg")
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return url
}

/// `page` drawn into a small greyscale bitmap, for asking where its ink is.
private func render(_ page: PDFPage, width: Int = 120) throws -> (pixels: [UInt8], width: Int, height: Int) {
    let box = visualPageBox(for: page)
    let height = Int((box.height / box.width * CGFloat(width)).rounded())
    var pixels = [UInt8](repeating: 255, count: width * height)
    try pixels.withUnsafeMutableBytes { buffer in
        let ctx = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                         bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        page.draw(with: .cropBox, to: ctx)
    }
    return (pixels, width, height)
}

/// Whether the corner of `page` as seen (`top`/`left`) is dark.
private func isDark(_ page: PDFPage, top: Bool, left: Bool) throws -> Bool {
    let r = try render(page)
    let x = left ? r.width / 20 : r.width - 1 - r.width / 20
    let row = top ? r.height / 20 : r.height - 1 - r.height / 20   // bitmap rows run top-down
    return r.pixels[row * r.width + x] < 128
}

@Suite("Landscape parts stay landscape (#39)")
@MainActor
struct LandscapeCombineTests {

    @Test("The paper turns to suit what goes on it")
    func paperFitting() {
        #expect(PaperSize.a4.pageSize(fitting: CGSize(width: 4000, height: 3000)) == a4Landscape)
        #expect(PaperSize.a4.pageSize(fitting: CGSize(width: 3000, height: 4000)) == PaperSize.a4.pageSize)
        #expect(PaperSize.a4.pageSize(fitting: CGSize(width: 100, height: 100)) == PaperSize.a4.pageSize)
        #expect(PaperSize.letter.pageSize(fitting: CGSize(width: 11, height: 8.5)) == CGSize(width: 792, height: 612))
    }

    @Test("A landscape picture becomes a landscape page")
    func landscapePicture() throws {
        let url = try writePicture(width: 1754, height: 1240)
        let page = try #require(pdfPages(fromImageAt: url).first)
        #expect(near(page.bounds(for: .mediaBox).size, a4Landscape))
        #expect(try isDark(page, top: true, left: true))
        let letter = try #require(pdfPages(fromImageAt: url, paper: .letter).first)
        #expect(near(letter.bounds(for: .mediaBox).size, CGSize(width: 792, height: 612)))
    }

    @Test("A phone photo stored sideways comes out the way it was taken")
    func cameraOrientation() throws {
        // Stored landscape, but the camera says "turn 90° clockwise to show": a portrait photo.
        let url = try writePicture(width: 1754, height: 1240, orientation: .right)
        let page = try #require(pdfPages(fromImageAt: url).first)
        #expect(near(page.bounds(for: .mediaBox).size, PaperSize.a4.pageSize))
        // The stored top-left corner turns to the top right.
        #expect(try isDark(page, top: true, left: false))
        #expect(try !isDark(page, top: true, left: true))
    }

    @Test("A turned photo keeps every pixel, turned")
    func turnedPhotoResolution() throws {
        let url = try writePicture(width: 3508, height: 2480, orientation: .left)   // A4 at 300 dpi
        let page = try #require(pdfPages(fromImageAt: url).first)
        #expect(near(page.bounds(for: .mediaBox).size, PaperSize.a4.pageSize))
        let images = embeddedImages(page)
        #expect(images.count == 1)
        #expect(images.first?.width == 2480 && images.first?.height == 3508)
    }

    @Test("Combine: blanks take the page before them, landscape or not")
    func blankPages() throws {
        let dir = temporaryFolder("landscape-blanks")
        let landscape = dir.appendingPathComponent("Guitar.pdf")
        writeDrawnPDF(pages: 3, size: a4Landscape, to: landscape)
        let portrait = dir.appendingPathComponent("Flute.pdf")
        writeDrawnPDF(pages: 1, to: portrait)

        let manager = CombineManager()
        manager.addBlankPage(after: [], undoManager: nil)                   // nothing before it
        manager.addFiles(urls: [landscape], undoManager: nil)
        manager.addBlankPage(after: [], undoManager: nil)                   // after Guitar's padding
        manager.addFiles(urls: [portrait], undoManager: nil)
        let out = dir.appendingPathComponent("out.pdf")
        manager.createCombinedPDF(to: out, options: CombineOutputOptions(addBlankPages: true)) { _, _, _ in }

        let doc = try #require(PDFDocument(url: out))
        let sizes = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.bounds(for: .mediaBox).size }
        // Blank, 3 Guitar pages + its padding blank, Blank Page, Flute + its padding blank.
        #expect(sizes.count == 8)
        guard sizes.count == 8 else { return }
        #expect(near(sizes[0], PaperSize.a4.pageSize))
        #expect(sizes[1...5].allSatisfy { near($0, a4Landscape) })
        #expect(sizes[6...7].allSatisfy { near($0, PaperSize.a4.pageSize) })
    }

    @Test("Combine: a landscape PDF keeps its pages, turned or drawn landscape")
    func landscapePDFs() throws {
        let dir = temporaryFolder("landscape-pdfs")
        let drawn = dir.appendingPathComponent("Drawn.pdf")
        writeDrawnPDF(pages: 1, size: a4Landscape, to: drawn)
        let turned = dir.appendingPathComponent("Turned.pdf")
        writeDrawnPDF(pages: 1, to: turned)
        let source = try #require(PDFDocument(url: turned))
        source.page(at: 0)?.rotation = 90
        #expect(source.write(to: turned))

        let manager = CombineManager()
        manager.addFiles(urls: [drawn, turned], undoManager: nil)
        let out = dir.appendingPathComponent("out.pdf")
        manager.createCombinedPDF(to: out, options: CombineOutputOptions()) { _, _, _ in }
        let doc = try #require(PDFDocument(url: out))
        #expect(doc.pageCount == 2)
        for index in 0..<doc.pageCount {
            #expect(near(visualPageBox(for: doc.page(at: index)).size, a4Landscape))
        }
    }

    @Test("Print: the paper goes the way most pages do")
    func paperOrientationFollowsMostPages() throws {
        func doc(_ sizes: [CGSize], rotation: Int = 0) -> PDFDocument {
            let doc = PDFDocument()
            for (i, size) in sizes.enumerated() {
                let page = PDFPage()
                page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
                page.rotation = rotation
                doc.insert(page, at: i)
            }
            return doc
        }
        let portrait = PaperSize.a4.pageSize
        // A portrait cover used to put every landscape part after it on portrait paper.
        #expect(paperOrientation(for: doc([portrait, a4Landscape, a4Landscape])) == .landscape)
        #expect(paperOrientation(for: doc([a4Landscape, portrait, portrait])) == .portrait)
        // A tie goes with the first page; a page turned 90° counts as seen.
        #expect(paperOrientation(for: doc([a4Landscape, portrait])) == .landscape)
        #expect(paperOrientation(for: doc([portrait, portrait], rotation: 90)) == .landscape)
        let info = try #require(printSettings(for: doc([portrait, a4Landscape, a4Landscape]),
                                              basedOn: NSPrintInfo(), wantsTwoSided: false))
        #expect(info.orientation == .landscape)
    }

    /// Printed to a file (never a printer): a portrait page on landscape paper is turned to
    /// fill it, as Preview does, rather than shrunk into the middle.
    @Test("Print: a page the other way round from the paper is turned to fill it")
    func printTurnsPagesToFit() throws {
        let dir = temporaryFolder("landscape-print")
        let doc = PDFDocument()
        for (i, size) in [a4Landscape, PaperSize.a4.pageSize, a4Landscape].enumerated() {
            // Pages inked edge to edge, so how much of the paper they cover is easy to measure.
            let url = dir.appendingPathComponent("\(i).pdf")
            var box = CGRect(origin: .zero, size: size)
            let ctx = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
            ctx.beginPDFPage(nil)
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(box)
            ctx.endPDFPage()
            ctx.closePDF()
            doc.insert(try #require(PDFDocument(url: url)?.page(at: 0)), at: i)
        }

        func middlePageCoverage(turnsPagesToFit: Bool) throws -> Double {
            let info = try #require(printSettings(for: doc, basedOn: NSPrintInfo(), wantsTwoSided: false))
            #expect(info.orientation == .landscape)
            let out = dir.appendingPathComponent("printed-\(turnsPagesToFit).pdf")
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
            let operation = try #require(printOperation(for: doc, info: info, turnsPagesToFit: turnsPagesToFit))
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            #expect(operation.run())
            let printed = try #require(PDFDocument(url: out))
            #expect(printed.pageCount == 3)
            let r = try render(try #require(printed.page(at: 1)))
            let row = r.height / 2
            let dark = (0..<r.width).filter { r.pixels[row * r.width + $0] < 128 }.count
            return Double(dark) / Double(r.width)
        }
        #expect(try middlePageCoverage(turnsPagesToFit: true) > 0.9)
        #expect(try middlePageCoverage(turnsPagesToFit: false) < 0.6)   // the old shrunk page
    }
}
