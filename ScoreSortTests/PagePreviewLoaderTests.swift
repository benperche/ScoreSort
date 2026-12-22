//
//  PagePreviewLoaderTests.swift
//  ScoreSortTests
//
//  Pages drawn ahead for Split's Step 1, so the page and its labels change together, and the
//  number keys that set the stride.
//

import Testing
import AppKit
import PDFKit
@testable import ScoreSort

@MainActor
@Suite("Page previews drawn ahead")
struct PagePreviewLoaderTests {

    private func pages(_ count: Int, size: CGSize = CGSize(width: 595, height: 842)) throws -> [PDFPage] {
        let url = temporaryFolder("previewloader").appendingPathComponent("Set.pdf")
        writeDrawnPDF(pages: count, size: size, to: url)
        let doc = try #require(PDFDocument(url: url))
        return (0..<count).compactMap { doc.page(at: $0) }
    }

    @Test("A drawn page is ready at once, and only as it was drawn")
    func keepsPictures() async throws {
        let pages = try pages(2)
        let loader = PagePreviewLoader()
        let first = PagePreviewLoader.Item(page: pages[0])
        #expect(loader.image(for: first, rotation: 0) == nil)
        let drawn = try #require(await loader.load(first, rotation: 0))
        #expect(loader.image(for: first, rotation: 0) === drawn)
        #expect(loader.image(for: first, rotation: 90) == nil)
        #expect(loader.image(for: .init(page: pages[0], stamp: Stamp(name: "T", text: "Band")), rotation: 0) == nil)
        #expect(loader.image(for: .init(page: pages[1]), rotation: 0) == nil)
        loader.removeAll()
        #expect(loader.image(for: first, rotation: 0) == nil)
    }

    @Test("Over the limit, the oldest pictures go and the newest stays")
    func limit() async throws {
        let pages = try pages(3)
        let one = 1190 * 1684 * 4
        let loader = PagePreviewLoader(byteLimit: one * 5 / 2)       // room for two
        for page in pages { _ = await loader.load(.init(page: page), rotation: 0) }
        #expect(pages.map { loader.image(for: .init(page: $0), rotation: 0) != nil } == [false, true, true])

        let tiny = PagePreviewLoader(byteLimit: 1)
        _ = await tiny.load(.init(page: pages[0]), rotation: 0)
        #expect(tiny.image(for: .init(page: pages[0]), rotation: 0) != nil)
    }

    @Test("A page already passed isn't drawn")
    func cancelled() async throws {
        let item = PagePreviewLoader.Item(page: try pages(1)[0])
        let loader = PagePreviewLoader()
        let task = Task { await loader.load(item, rotation: 0) }
        task.cancel()                                                // before it can start
        #expect(await task.value == nil)
        #expect(loader.image(for: item, rotation: 0) == nil)
    }

    @Test("A scan that calls each pixel a point is drawn at a sensible size")
    func hugePage() throws {
        let page = try pages(1, size: CGSize(width: 2480, height: 3508))[0]
        let source = try #require(page.scanRenderSource)
        let preview = try #require(renderPagePreview(source, stamp: nil, extraRotation: 0))
        #expect(preview.image.height <= 3001 && preview.image.height >= 2990)
        #expect(preview.pointSize == CGSize(width: 2480, height: 3508))
    }

    @Test("The pages drawn ahead are the ones the arrow keys go to")
    func likelyNextPages() throws {
        let url = temporaryFolder("likelynext").appendingPathComponent("Set.pdf")
        writeDrawnPDF(pages: 12, size: CGSize(width: 595, height: 842), to: url)
        let model = SplitModel()
        #expect(model.likelyNextPages.isEmpty)
        model.load(from: url)
        #expect(model.likelyNextPages == [1, 2])
        model.stride = 4
        model.applyStride()
        model.currentPage = 5
        #expect(model.likelyNextPages == [6, 4, 8, 7])
        #expect(model.canSwapWithNext)
        model.currentPage = 11
        #expect(model.likelyNextPages == [10, 8])
        #expect(!model.canSwapWithNext)
    }

    @Test("1 to 9 set the stride; nothing else does")
    func strideKeys() {
        #expect(["1", "3", "9"].map { SplitModel.stride(forKey: $0) } == [1, 3, 9])
        #expect(["0", "", "12", "s", "R", " ", "-"].allSatisfy { SplitModel.stride(forKey: $0) == nil })
    }
}
