//
//  PDFPageView.swift
//  ScoreSort
//
//  A page drawn as a fitted image on white (`PDFPageView`): Split Step 1, Rotate, booklet
//  thumbnails.
//  Moved out of the main file (ScoreSortApp.swift) in #16; one module, so nothing imports it.
//

import SwiftUI
@preconcurrency import PDFKit
import UniformTypeIdentifiers
import Combine

// MARK: - PDF Page View
/// A page shown as a picture, fitted to the space on white — the Split and Rotate previews.
///
/// Deliberately not a `PDFView`. The preview is an image anyway (it can carry a stamp and a
/// rotation without touching the real page), and on recent macOS a `PDFView` showing a page
/// that's only an image runs Live Text recognition on it — every time the preview updated —
/// costing CPU and flooding the console with TextRecognition "Unable to find a valid E5"
/// warnings. An image view does none of that.
struct PDFPageView: View {
    let page: PDFPage?
    /// Extra clockwise rotation to show, in degrees (PDF convention), on top of the page's own.
    let rotation: Int
    /// Drawn into the preview image when set, so the Split tab can show what its output will
    /// look like. Nil elsewhere.
    var stamp: Stamp? = nil
    /// Put before "page N" when VoiceOver reads the preview ("Before", "After"). Nil: just the page.
    var accessibilityName: String? = nil
    /// Keeps pictures ready, for a preview people step through. With one, a page whose picture
    /// isn't ready fades the old picture, so it can't be taken for the page the labels name.
    var loader: PagePreviewLoader? = nil
    /// The pages to draw ahead, likeliest first (needs `loader`).
    var nearby: [PagePreviewLoader.Item] = []

    /// What VoiceOver says for the picture: which page it is.
    private var accessibilityDescription: String {
        let page = page.flatMap { p in p.label.map { "page \($0)" } } ?? "page"
        return [accessibilityName, page].compactMap { $0 }.joined(separator: ", ").capitalizingFirstLetter()
    }

    /// What the picture depends on — re-rendered only when one of these changes.
    private struct Key: Equatable {
        let page: PDFPage?
        let rotation: Int
        let stamp: Stamp?

        static func == (a: Key, b: Key) -> Bool {
            a.page === b.page && a.rotation == b.rotation && a.stamp == b.stamp
        }
    }

    private struct Shown {
        let key: Key
        let image: NSImage
    }

    @State private var shown: Shown?

    private var key: Key { Key(page: page, rotation: rotation, stamp: stamp) }

    /// This page's own picture, if it's ready: on screen already, or drawn ahead by `loader`.
    private var readyImage: NSImage? {
        if let shown, shown.key == key { return shown.image }
        return page.flatMap { loader?.image(for: .init(page: $0, stamp: stamp), rotation: rotation) }
    }

    var body: some View {
        let ready = readyImage
        let showsAnotherPage = ready == nil && shown?.key.page !== page
        ZStack {
            Color.white
            if page != nil, let image = ready ?? shown?.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(4)
                    .opacity(loader != nil && showsAnotherPage ? 0.12 : 1)
            }
        }
        // One picture to VoiceOver, named by its page.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(.isImage)
        // Renders when the page, rotation or stamp changes; the previous picture stays up
        // until the new one is ready, so stepping through pages doesn't flash blank.
        .task(id: key) {
            let key = key
            guard let page else { shown = nil; return }
            if let loader, page.scanRenderSource != nil {
                let image = await loader.load(.init(page: page, stamp: stamp), rotation: rotation)
                guard !Task.isCancelled else { return }
                if let image { shown = Shown(key: key, image: image) }
                // Then the pages an arrow key would go to, until the page changes.
                for item in nearby where !Task.isCancelled {
                    _ = await loader.load(item, rotation: rotation)
                }
                return
            }
            // Draw off the main thread through Core Graphics, so paging through a big scan
            // with the arrow keys never waits on a page (#34). When the page changes again
            // before this one is ready, the task is cancelled and its picture dropped.
            if let source = page.scanRenderSource {
                let stamp = stamp, rotation = rotation
                let preview = await Task.detached(priority: .userInitiated) {
                    renderPagePreview(source, stamp: stamp, extraRotation: rotation)
                }.value
                guard !Task.isCancelled, let preview else { return }
                shown = Shown(key: key, image: NSImage(cgImage: preview.image, size: preview.pointSize))
            } else {
                // A page built in memory has no Core Graphics page: PDFKit draws it, here.
                shown = Self.render(page, rotation: rotation, stamp: stamp).map { Shown(key: key, image: $0) }
            }
        }
    }

    /// The page as it reads (its own rotation applied), at 2× for a sharp preview, with the
    /// stamp drawn in and any extra rotation applied.
    private static func render(_ page: PDFPage, rotation: Int, stamp: Stamp?) -> NSImage? {
        let mediaBox = page.bounds(for: .mediaBox)
        let own = ((page.rotation % 360) + 360) % 360
        let size = own == 90 || own == 270
            ? NSSize(width: mediaBox.height, height: mediaBox.width)
            : NSSize(width: mediaBox.width, height: mediaBox.height)
        guard size.width > 0, size.height > 0 else { return nil }
        var image = page.thumbnail(of: NSSize(width: size.width * 2, height: size.height * 2), for: .mediaBox)
        image.size = size   // points, so a stamp lands where it does on the real page
        if let stamp { image = imageWithStamp(image, stamp: stamp) }
        return rotated(image, clockwise: rotation)
    }

    /// `image` turned clockwise by a multiple of 90°.
    private static func rotated(_ image: NSImage, clockwise degrees: Int) -> NSImage {
        let turns = ((degrees % 360) + 360) % 360 / 90
        guard turns != 0, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let out = rotatedImage(cg, clockwise: degrees) else { return image }
        let pointSize = turns % 2 == 0 ? image.size : NSSize(width: image.size.height, height: image.size.width)
        return NSImage(cgImage: out, size: pointSize)
    }
}

// MARK: - Drawing pages ahead

/// Page pictures kept ready for a preview people step through (Split's Step 1), so the page and
/// the labels about it change together. Draws one page at a time off the main thread: with an
/// arrow held down, pages already passed are skipped instead of queueing up behind each other.
final class PagePreviewLoader {
    struct Item {
        let page: PDFPage
        var stamp: Stamp? = nil
    }

    private struct Entry {
        let item: Item
        let rotation: Int
        let image: NSImage
        let bytes: Int
    }

    /// Oldest first.
    private var entries: [Entry] = []
    private let byteLimit: Int
    private let queue = PagePreviewQueue()

    init(byteLimit: Int = 200_000_000) { self.byteLimit = byteLimit }

    /// The picture, if it's ready.
    func image(for item: Item, rotation: Int) -> NSImage? {
        index(of: item, rotation: rotation).map { entries[$0].image }
    }

    /// The picture, drawing it if need be. Nil if it can't be drawn, or the task was cancelled
    /// before its turn came; one already being drawn is finished and kept.
    func load(_ item: Item, rotation: Int) async -> NSImage? {
        if let i = index(of: item, rotation: rotation) {
            entries.append(entries.remove(at: i))
            return entries.last?.image
        }
        guard let source = item.page.scanRenderSource,
              let preview = await queue.render(source, stamp: item.stamp, rotation: rotation) else { return nil }
        if let i = index(of: item, rotation: rotation) { return entries[i].image }
        let image = NSImage(cgImage: preview.image, size: preview.pointSize)
        entries.append(Entry(item: item, rotation: rotation, image: image,
                             bytes: preview.image.bytesPerRow * preview.image.height))
        while entries.count > 1, entries.reduce(0, { $0 + $1.bytes }) > byteLimit { entries.removeFirst() }
        return image
    }

    /// Lets go of every picture (and the pages they're of): the document has changed or closed.
    func removeAll() { entries = [] }

    private func index(of item: Item, rotation: Int) -> Int? {
        entries.firstIndex { $0.item.page === item.page && $0.rotation == rotation && $0.item.stamp == item.stamp }
    }
}

/// Draws `PagePreviewLoader`'s pages, one at a time.
private actor PagePreviewQueue {
    private var last: (page: CGPDFPage, stamp: Stamp?, rotation: Int, preview: PagePreviewImage)?

    func render(_ source: ScanRenderSource, stamp: Stamp?, rotation: Int) -> PagePreviewImage? {
        guard !Task.isCancelled else { return nil }
        // Just drawn, for a request that was waiting its turn: the page people arrowed to
        // while it was being drawn ahead.
        if let last, last.page === source.page, last.stamp == stamp, last.rotation == rotation { return last.preview }
        guard let preview = renderPagePreview(source, stamp: stamp, extraRotation: rotation) else { return nil }
        last = (source.page, stamp, rotation, preview)
        return preview
    }
}

/// A rendered page preview: the bitmap, and the size in points it stands for (the page as it
/// reads, so a stamp drawn on it lands where it does on the real page).
nonisolated struct PagePreviewImage: @unchecked Sendable {
    let image: CGImage
    let pointSize: CGSize
}

/// `PDFPageView`'s picture of a page, drawn through Core Graphics so it can run off the main
/// thread (`renderScan` touches no PDFKit). Twice the page's point size for a sharp preview, but
/// at most 3,000 pixels on the long side: some scans call each pixel a point, and drawing those
/// at twice their size was slow and never visible. Then the stamp drawn in, then any extra clockwise rotation applied.
nonisolated func renderPagePreview(_ source: ScanRenderSource, stamp: Stamp?, extraRotation: Int) -> PagePreviewImage? {
    let points = source.visualSize
    guard points.width > 0, points.height > 0,
          var image = renderScan(source, width: Int((points.width * min(2, 3000 / max(points.width, points.height))).rounded()))
    else { return nil }
    if let stamp, stamp.isDrawable {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.scaleBy(x: CGFloat(image.width) / points.width, y: CGFloat(image.height) / points.height)
        drawStamp(stamp, in: ctx, pageBox: CGRect(origin: .zero, size: points))
        guard let stamped = ctx.makeImage() else { return nil }
        image = stamped
    }
    let turns = ((extraRotation % 360) + 360) % 360 / 90
    guard turns != 0 else { return PagePreviewImage(image: image, pointSize: points) }
    guard let turned = rotatedImage(image, clockwise: extraRotation) else { return nil }
    return PagePreviewImage(image: turned,
                            pointSize: turns % 2 == 0 ? points : CGSize(width: points.height, height: points.width))
}

/// `image` turned clockwise by a multiple of 90°; the same image when there's no turn.
nonisolated func rotatedImage(_ image: CGImage, clockwise degrees: Int) -> CGImage? {
    let turns = ((degrees % 360) + 360) % 360 / 90
    guard turns != 0 else { return image }
    let w = image.width, h = image.height
    let (outW, outH) = turns % 2 == 0 ? (w, h) : (h, w)
    guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    // Core Graphics is y-up, so a clockwise turn on screen is a negative angle here.
    ctx.translateBy(x: CGFloat(outW) / 2, y: CGFloat(outH) / 2)
    ctx.rotate(by: -CGFloat(turns) * .pi / 2)
    ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
    return ctx.makeImage()
}
