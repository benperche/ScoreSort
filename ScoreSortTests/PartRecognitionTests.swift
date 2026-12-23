//
//  PartRecognitionTests.swift
//  ScoreSortTests
//
//  #17: reading part names off the page. The interpretation is tested with plain lines; the
//  recognition itself with a page drawn through Core Graphics.
//

import Testing
import Foundation
import AppKit
import PDFKit
@testable import ScoreSort

private func line(_ text: String, x: CGFloat = 0.05, y: CGFloat, h: CGFloat = 0.02, conf: Float = 0.9) -> RecognizedLine {
    RecognizedLine(text: text, box: CGRect(x: x, y: y, width: 0.2, height: h), confidence: conf)
}

@MainActor
@Suite("Part recognition: reading the lines")
struct PartRecognitionTests {
    private let band = InstrumentOrders.defaultOrders["band"]!

    @Test("instruments are matched as whole words only")
    func wholeWords() {
        #expect(instrumentInPageText("Clarinet in B♭ 2", order: band)?.1 == "clarinet")
        #expect(instrumentInPageText("Hornpipe", order: band) == nil)
        #expect(instrumentInPageText("The Embassy March", order: band) == nil)
        #expect(instrumentInPageText("Bass Clarinet", order: band)?.1 == "bass clarinet")
    }

    @Test("the part name is the instrument line nearest the top, not the title")
    func partName() {
        let lines = [line("Allegro moderato", y: 0.2), line("Flute 1", y: 0.08), line("Trumpet Voluntary", x: 0.3, y: 0.05, h: 0.04)]
        #expect(partNameLine(in: lines, order: band, ignoring: ["trumpet voluntary"])?.text == "Flute 1")
    }

    @Test("the preview looks at the part name, or the first text from the top if there's none")
    func focus() {
        let named = [line("Dedicated to someone", x: 0.4, y: 0.05), line("Oboe", x: 0.6, y: 0.1)]
        #expect(partNameFocus(in: named, order: band)?.minX == 0.6)
        let unnamed = [line("EBONY CONCERTO", x: 0.2, y: 0.15), line("Dedicated", x: 0.4, y: 0.09)]
        #expect(partNameFocus(in: unnamed, order: band)?.minY == 0.09)
        #expect(partNameFocus(in: [], order: band) == nil)
    }

    @Test("titles repeated on each part's first page are set aside; a part's own header isn't")
    func repeated() {
        let title = line("Shea Butter Suite", y: 0.03)
        let pages: [[RecognizedLine]] = [[title, line("Flute", y: 0.08)], [line("Flute", y: 0.05)], [line("Flute", y: 0.05)],
                                         [title, line("Oboe", y: 0.08)], [line("Oboe", y: 0.05)], [title, line("Clarinet", y: 0.08)]]
        let r = repeatedLines(pages)
        #expect(r.contains("shea butter suite"))
        #expect(!r.contains("flute"))
    }

    @Test("parts start where the name changes; unnamed pages belong to the part before")
    func suggested() {
        let parts = suggestedParts(pageNames: ["Flute", nil, "Flute", "Oboe", nil, "Clarinet 1", "Clarinet 2"])
        #expect(parts == [SuggestedPart(startPage: 0, name: "Flute"), SuggestedPart(startPage: 3, name: "Oboe"),
                          SuggestedPart(startPage: 5, name: "Clarinet 1"), SuggestedPart(startPage: 6, name: "Clarinet 2")])
        #expect(suggestedParts(pageNames: [nil, nil, nil, "Flute"]).isEmpty)   // nothing reliable near the start
        #expect(suggestedParts(pageNames: ["Flute"]).isEmpty)
    }

    @Test("a name is tidied the way it would be typed")
    func tidy() {
        #expect(tidiedPartName("clarinet in B♭  2") == "Clarinet In Bb 2")
        #expect(tidiedPartName("FLUTE") == "FLUTE")
    }
}

/// Reading hand-copied parts: the cases come from the *Ebony Concerto* rental parts, as Vision
/// read them.
@MainActor
@Suite("Part recognition: misreadings, cues, scores and titles")
struct PartRecognitionRobustnessTests {
    private let band = InstrumentOrders.defaultOrders["band"]!
    private let jazz = InstrumentOrders.defaultOrders["jazz"]!

    private func name(_ text: String, order: [String], x: CGFloat = 0.1, y: CGFloat = 0.09, h: CGFloat = 0.025) -> String? {
        let matcher = InstrumentMatcher(order: order)
        return partNameMatch(in: [line(text, x: x, y: y, h: h, conf: 1)], matcher: matcher)
            .map { recognisedPartName(line: $0.line.text, match: $0.match, order: order) }
    }

    @Test("lookalike letters cost half an edit")
    func distance() {
        #expect(misreadDistance("horn", "horn") == 0)
        #expect(misreadDistance("horx", "horn") == 1)
        #expect(misreadDistance("jrumbet", "trumpet") == 1)        // j/t and b/p
        #expect(misreadDistance("", "oboe") == 4)
    }

    @Test("misread names match their instrument, about one letter in four")
    func forgiving() {
        let m = InstrumentMatcher(order: band)
        #expect(m.match("Irombrne", forgiving: true)?.instrument == "trombone")
        #expect(m.match("Horx", forgiving: true)?.instrument == "horn")
        #expect(m.match("Eb Alte Sexabhene I", forgiving: true)?.instrument == "alto saxophone")
        #expect(m.match("Irombrne") == nil)                          // only when asked to forgive
        #expect(m.match("Brass", forgiving: true) == nil)            // a section, not a bass
        #expect(m.match("Hornpipe", forgiving: true) == nil)
        #expect(m.match("Embassy", forgiving: true) == nil)
        #expect(m.match("Allegro", forgiving: true) == nil)
    }

    @Test("names come from the instrument matched, with the part number written")
    func names() {
        #expect(name("Eb Alte Sexabhene I", order: band) == "Alto Saxophone 1")
        #expect(name("Jrumbet IV in Bb", order: band) == "Trumpet 4")
        #expect(name("Jrombore II", order: band) == "Trombone 2")
        #expect(name("2nd Clarinet", order: band) == "Clarinet 2")
        #expect(name("Horn in F 3", order: band) == "Horn 3")
        #expect(name("Horx", order: band) == "Horn")
        #expect(name("SOLO Bb CLARINET", order: band) == "Solo Clarinet")
        #expect(name("SOLO Bb CLARINET", order: jazz) == "Solo Clarinet")   // not jazz's "solo bb"
        #expect(name("Alto", order: band) == "Alto Saxophone")
        #expect(name("Baritone", order: jazz) == "Baritone Saxophone")
        #expect(name("Baritone", order: band) == "Baritone")
        #expect(name("El Baritene Sraphene", order: band) == "Baritone Saxophone")
    }

    @Test("cues aren't part names: in brackets, low on the page, at the right, too small, too long")
    func cues() {
        #expect(name("(Bass Clar.)", order: band) == nil)
        #expect(name("Bass Clarinet", order: band, y: 0.3) == nil)
        #expect(name("Clarinet", order: band, x: 0.75) == nil)
        #expect(name("Alto S.", order: band, h: 0.009) == nil)
        #expect(name("Please note that the trumpet part must be returned", order: band) == nil)
        #expect(name("Clarinet", order: band) == "Clarinet")
    }

    @Test("a page naming three instruments is a score, with no part name")
    func score() {
        let labels = [line("Bb Clorinel", y: 0.11, h: 0.012), line("Eb Altos", y: 0.15, h: 0.012),
                      line("Rb Tenors", y: 0.18, h: 0.012), line("86 Boss Clorinel", y: 0.26, h: 0.012)]
        let matcher = InstrumentMatcher(order: band)
        #expect(looksLikeScorePage(labels, matcher: matcher))
        #expect(partNameMatch(in: labels, matcher: matcher) == nil)
        #expect(!looksLikeScorePage([line("Flute 1", y: 0.08), line("(Oboe)", y: 0.3)], matcher: matcher))
        #expect(readParts([labels, []], order: band).pageNames == ["Score", nil])
    }

    @Test("a percussion part listing what it plays isn't a score; a score with percussion still is")
    func percussionPart() {
        let matcher = InstrumentMatcher(order: band)
        let mallets = [line("Mallet Percussion", y: 0.05, h: 0.02), line("Bells", y: 0.09, h: 0.012),
                       line("Xylophone", y: 0.11, h: 0.012), line("Vibraphone", y: 0.13, h: 0.012)]
        #expect(!looksLikeScorePage(mallets, matcher: matcher))
        #expect(readParts([mallets, []], order: band).pageNames == ["Mallet Percussion", nil])

        let drums = [line("Percussion 1", y: 0.05, h: 0.02), line("Snare Drum", y: 0.12, h: 0.012),
                     line("Crash Cymbals", y: 0.15, h: 0.012), line("Timpani", y: 0.18, h: 0.012)]
        #expect(readParts([drums, []], order: band).pageNames == ["Percussion 1", nil])

        let score = [line("Trumpet", y: 0.1, h: 0.012), line("Piano", y: 0.15, h: 0.012), line("Drums", y: 0.2, h: 0.012)]
        #expect(looksLikeScorePage(score, matcher: matcher))
    }

    /// A part's first page: its name, the title and the composer as read.
    private func firstPage(_ part: String, title: String = "EBONY CONCERTO") -> [RecognizedLine] {
        [line(part, y: 0.09, h: 0.025), line(title, x: 0.4, y: 0.17, h: 0.04), line("I. STRAVINSKY", x: 0.7, y: 0.11, h: 0.03)]
    }

    @Test("pages carrying the first page's title start the parts, named or not")
    func titles() {
        let pages: [[RecognizedLine]?] = [
            firstPage("Horx"),
            [line("Bb Clarinet", y: 0.12)],                         // a doubling inside the part
            [line("HARMON", x: 0.4, y: 0.1)],                      // a direction, on several pages
            firstPage("Z Jrumbet I inBb", title: "EBONt COnCERTe"),
            [line("HARMON", x: 0.4, y: 0.1)],
            firstPage("Jrumtat", title: "EBINY CONCERTA"),          // name unreadable: still a part
            [],
        ]
        let reading = readParts(pages, order: band)
        #expect(reading.method == "titles")
        #expect(reading.parts == [SuggestedPart(startPage: 0, name: "Horn"), SuggestedPart(startPage: 3, name: "Trumpet 1"),
                                  SuggestedPart(startPage: 5, name: "")])
        #expect(reading.pageNames[1] == "Clarinet")                // read, but not a new part
    }

    /// Windward Passage: "mf cresc." under page 1's first staff, "p cresc." at the top of other
    /// parts' second pages, and each of those was split off as a part.
    @Test("a direction in the first line of music isn't a title, known or not",
          arguments: ["p cresc.", "sweetly now"])
    func directionsDontStartParts(direction: String) {
        let first = { (part: String) in self.firstPage(part, title: "WINDWARD PASSAGE") }
        let later = { (part: String) in [line(part, x: 0.45, y: 0.04), line(direction, x: 0.5, y: 0.13)] }
        let pages: [[RecognizedLine]?] = [
            first("PICCOLO (Opt.)") + [line(direction == "p cresc." ? "mf cresc" : direction, x: 0.65, y: 0.17)],
            [line("PICCOLO (Opt.)", x: 0.43, y: 0.04)],
            first("Flute 1"), later("Flute 1"), first("Oboe"), later("Oboe"),
            first("Bassoon"), later("Bassoon"), first("Bb Clarinet 1"), later("Bb Clarinet 1"), first("Timpani"),
        ]
        #expect(readParts(pages, order: band).parts == [
            SuggestedPart(startPage: 0, name: "Piccolo"), SuggestedPart(startPage: 2, name: "Flute 1"),
            SuggestedPart(startPage: 4, name: "Oboe"), SuggestedPart(startPage: 6, name: "Bassoon"),
            SuggestedPart(startPage: 8, name: "Clarinet 1"), SuggestedPart(startPage: 10, name: "Timpani")])
    }

    @Test("a title only on the first page is one part, whatever it names later")
    func oneTitle() {
        let pages: [[RecognizedLine]?] = [firstPage("Alto Sax I"), [], [line("Bb Clarinet", y: 0.12)], []]
        let reading = readParts(pages, order: band)
        #expect(reading.parts == [SuggestedPart(startPage: 0, name: "Alto Saxophone 1")])
    }

    @Test("a one-part file takes its first page's name, never a doubling further on (#41)")
    func doublingLaterIsNotTheName() {
        // 05 Ebony Tenor 2: page 1's name unread, "Bass Clarinet" (a doubling) at the top of page 2.
        let unread: [[RecognizedLine]?] = [[line("EBONY CONCERTO", x: 0.4, y: 0.17, h: 0.04)],
                                           [line("Bass Clarinet", y: 0.06)], []]
        #expect(readParts(unread, order: band).parts == [SuggestedPart(startPage: 0, name: "")])

        let named: [[RecognizedLine]?] = [firstPage("Tenor Sax 2"), [line("Bass Clarinet", y: 0.06)], []]
        #expect(readParts(named, order: band).parts == [SuggestedPart(startPage: 0, name: "Tenor Saxophone 2")])

        // A score with a cover: "Score" from page 2 still names it.
        let staves = ["Flute", "Clarinet", "Alto Sax", "Trumpet"].enumerated().map { i, s in line(s, y: 0.22 + CGFloat(i) * 0.04) }
        let score: [[RecognizedLine]?] = [[line("EBONY CONCERTO", x: 0.4, y: 0.17, h: 0.04)],
                                          [line("EBONY CONCERTO", x: 0.4, y: 0.05, h: 0.04)] + staves, staves]
        #expect(readParts(score, order: band).parts == [SuggestedPart(startPage: 0, name: "Score")])
    }

    @Test("a line telling the player to change instrument is never the part name (#41)")
    func instrumentChangeLines() {
        for text in ["to Bass Clarinet", "Take Flute", "muta in A", "Change to Soprano Sax", "CHG. TO CLAR."] {
            #expect(isInstrumentChangeLine(text), "\(text)")
            #expect(partNameMatch(in: [line(text, y: 0.08)], matcher: InstrumentMatcher(order: band)) == nil, "\(text)")
        }
        for text in ["Tenor Saxophone 2", "Alto Sax 1 / doubling Flute", "Trombone 2", "Tuba"] {
            #expect(!isInstrumentChangeLine(text), "\(text)")
        }
    }

    @Test("without titles, parts start where the name changes")
    func byName() {
        let pages: [[RecognizedLine]?] = [[line("Flute", y: 0.08)], [], [line("Oboe", y: 0.08)], [line("Oboe", y: 0.05)]]
        let reading = readParts(pages, order: band)
        #expect(reading.method == "names")
        #expect(reading.parts == [SuggestedPart(startPage: 0, name: "Flute"), SuggestedPart(startPage: 2, name: "Oboe")])
    }

    @Test("too few pages read, or nothing recognised, suggests nothing and says why")
    func fallback() {
        let unread = readParts([nil, nil, [line("Flute", y: 0.08)]], order: band)
        #expect(unread.parts.isEmpty)
        #expect(unread.problem?.contains("Only 1 of 3") == true)
        let failed = readParts([nil, nil], order: band)
        #expect(failed.parts.isEmpty && failed.problem != nil)
        let blank = readParts([[], []], order: band)
        #expect(blank.parts.isEmpty && blank.problem?.contains("No text") == true)
        let unnamed = readParts([[line("Allegro", y: 0.1)], [line("Andante", y: 0.1)]], order: band)
        #expect(unnamed.parts.isEmpty && unnamed.problem != nil)
    }
}

@MainActor
@Suite("Part recognition: the page cache")
struct PageTextCacheTests {
    @Test("a page's text is remembered until the page is cut differently or goes")
    func remembers() throws {
        let cache = PageTextCache()
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 595, height: 842), for: .mediaBox)
        #expect(cache.lines(for: page) == nil)
        cache.store([line("Flute", y: 0.1)], for: page)
        #expect(cache.lines(for: page)?.first?.text == "Flute")
        page.setBounds(CGRect(x: 0, y: 0, width: 297, height: 842), for: .cropBox)   // Split Double Pages
        #expect(cache.lines(for: page) == nil)
        #expect(cache.lines(for: PDFPage()) == nil)
    }
}

@Suite("Part recognition: on a drawn page")
struct PartRecognitionPageTests {

    // GitHub's macOS runners can't run Vision's text recognition (it fails to compile its
    // model: "E5RT … compile failed"), so CI skips this one; it runs on a real Mac.
    @Test("Vision reads a part name drawn at the top of a page, and where it is",
          .disabled(if: ProcessInfo.processInfo.environment["SCORESORT_CI_NO_VISION"] != nil,
                    "Vision text recognition isn't available on GitHub's runner"))
    func readsDrawnName() throws {
        let url = temporaryFolder("ocr").appendingPathComponent("Part.pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let ctx = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(box)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSAttributedString(string: "Trumpet 2", attributes: [.font: NSFont.boldSystemFont(ofSize: 22)])
            .draw(at: CGPoint(x: 360, y: 770))   // near the top right
        NSGraphicsContext.current = previous
        ctx.endPDFPage(); ctx.closePDF()

        let source = try #require(PDFDocument(url: url)?.page(at: 0)?.scanRenderSource)
        let lines = recognizePageText(source)
        let name = try #require(lines?.first { $0.text.lowercased().contains("trumpet") })
        #expect(name.box.minX > 0.5)                 // right half
        #expect(name.box.minY < 0.15)                // near the top
    }
}

/// `read-parts` (#17), with the lines a page "reads" handed in, so it runs without Vision.
@MainActor
@Suite("Command line: read-parts")
struct CLIReadPartsTests {
    private let band = InstrumentOrders.defaultOrders["band"]!

    private func pdf(pages: Int) -> URL {
        let url = temporaryFolder("readparts").appendingPathComponent("Ebony.pdf")
        writeDrawnPDF(pages: pages, size: CGSize(width: 595, height: 842), to: url)
        return url
    }

    private func firstPage(_ part: String) -> [RecognizedLine] {
        [line(part, y: 0.09, h: 0.025), line("EBONY CONCERTO", x: 0.4, y: 0.17, h: 0.04)]
    }

    @Test("reports each page's name and the parts, ready for split")
    func parts() throws {
        let read: [[RecognizedLine]?] = [firstPage("Horx"), [], [], firstPage("Jrumbet IV in Bb"), [], firstPage("Hert")]
        let result = try ScoreSortCLI.runReadParts(file: pdf(pages: 6), pages: nil, order: band, recognise: { _ in read })
        #expect(!result.isError)
        #expect(result.json["pagesRead"] as? Int == 6)
        let parts = try #require(result.json["parts"] as? [[String: Any]])
        #expect(parts.map { $0["pages"] as? String } == ["1-3", "4-5", "6"])
        #expect(parts.map { $0["name"] as? String } == ["Horn", "Trumpet 4", ""])
        #expect(result.json["foundBy"] as? String == "titles")
        let pages = try #require(result.json["pages"] as? [[String: Any]])
        #expect(pages[0]["partName"] as? String == "Horn")
        #expect((pages[0]["topText"] as? [String])?.first == "Horx")
        #expect((result.json["hints"] as? [String])?.contains { $0.contains("preview") } == true)
    }

    @Test("pages that can't be read are reported, and too few suggest nothing")
    func unreadable() throws {
        let result = try ScoreSortCLI.runReadParts(file: pdf(pages: 3), pages: nil, order: band, recognise: { $0.map { _ in nil } })
        #expect(!result.isError)
        #expect(result.json["parts"] == nil)
        #expect((result.json["problem"] as? String)?.contains("couldn't read") == true)
        let pages = try #require(result.json["pages"] as? [[String: Any]])
        #expect(pages.allSatisfy { $0["read"] as? Bool == false })
    }

    @Test("Pages still side by side are flagged, with split-scans first (#40)")
    func doublePages() throws {
        let url = temporaryFolder("readparts").appendingPathComponent("Uncut.pdf")
        writeDrawnPDF(pages: 3, size: CGSize(width: 1330, height: 935), to: url)
        let result = try ScoreSortCLI.runReadParts(file: url, pages: nil, order: band, recognise: { $0.map { _ in [] } })
        #expect(result.json["doublePages"] as? Bool == true)
        #expect((result.json["hints"] as? [String])?.contains { $0.contains("split-scans") } == true)
        #expect(result.text.contains("side by side"))

        let single = try ScoreSortCLI.runReadParts(file: pdf(pages: 3), pages: nil, order: band, recognise: { $0.map { _ in [] } })
        #expect(single.json["doublePages"] as? Bool == false)
    }

    @Test("--pages reads only those pages and suggests no parts")
    func somePages() throws {
        var asked = 0
        let result = try ScoreSortCLI.runReadParts(file: pdf(pages: 5), pages: "2-3", order: band,
                                                   recognise: { sources in asked = sources.count; return sources.map { _ in [] } })
        #expect(asked == 2)
        #expect((result.json["pages"] as? [[String: Any]])?.map { $0["page"] as? Int } == [2, 3])
        #expect(result.json["parts"] == nil)
    }

    @Test("the command is read-only and registered; the MCP tool says so")
    func registered() throws {
        let spec = try #require(ScoreSortCLI.command(named: "read-parts"))
        #expect(spec.valueOptions == ["pages", "ensemble"])
        let tool = try #require(ScoreSortMCPServer.tools.first { $0.name == "scoresort_read_parts" })
        #expect(tool.command == "read-parts")
        #expect(tool.effect == .readsOnly)
        #expect(throws: (any Error).self) { try ScoreSortCLI.parseEnsemble("brass band") }
    }
}

// MARK: - Running headers and upside-down readings

/// From *Xerxes* (97 pages): engraved parts whose later pages say "Trumpet 3 : 2".
@MainActor
@Suite("Part recognition: running headers")
struct RunningHeaderTests {
    private let band = InstrumentOrders.defaultOrders["band"]!

    /// A part's first page, `name` nil when it couldn't be read.
    private func first(_ name: String?, title: Bool = true) -> [RecognizedLine] {
        (name.map { [line($0, y: 0.06)] } ?? []) + (title ? [line("Xerxes", x: 0.45, y: 0.06), line("John Mackey", x: 0.8, y: 0.08)] : [])
    }
    private func later(_ header: String) -> [RecognizedLine] { [line(header, y: 0.04), line("89", y: 0.1)] }
    private func parts(_ pages: [[RecognizedLine]?]) -> [SuggestedPart] { readParts(pages, order: band).parts }

    @Test("a header is a name, a colon and a page number; a part number isn't one")
    func shape() {
        #expect(runningHeader(in: later("Trumpet 3 : 2")) == RunningHeader(part: "Trumpet 3", page: 2))
        #expect(runningHeader(in: later("Bb Clarinet | :3")) == RunningHeader(part: "Bb Clarinet I", page: 3))
        for text in ["Trumpet 3", "Percussion : Key", "tune: F, B, C", ": 2", "Flute : 1", "(Flute) : 2", "4:4"] {
            #expect(runningHeader(in: later(text)) == nil, "\(text)")
        }
        #expect(runningHeader(in: [line("Trumpet 3 : 2", y: 0.3)]) == nil)
    }

    @Test("a header names a part whose first page couldn't be read, but not over its own name")
    func names() {
        #expect(parts([first("Piccolo"), later("Piccolo : 2"), first(nil), later("Trumpet 3 : 2"),
                       first("Euphonium (T.C.)"), later("Euphonium : 2"), first("Horn 1"), later("Horn | : 2")])
            == [SuggestedPart(startPage: 0, name: "Piccolo"), SuggestedPart(startPage: 2, name: "Trumpet 3"),
                SuggestedPart(startPage: 4, name: "Euphonium TC"), SuggestedPart(startPage: 6, name: "Horn 1")])
    }

    @Test("a header finds a part whose title couldn't be read either")
    func starts() {
        #expect(parts([first("Bassoon 2"), later("Bassoon 2 : 2"), first("Contrabassoon", title: false), later("Contrabassoon : 2"),
                       [], later("Bb Contrabass Clarinet : 2"), later("Bb Contrabass Clarinet : 3"), first("Tuba"), later("Tuba : 2")])
            == [SuggestedPart(startPage: 0, name: "Bassoon 2"), SuggestedPart(startPage: 2, name: "Contrabassoon"),
                SuggestedPart(startPage: 4, name: "Contrabass Clarinet"), SuggestedPart(startPage: 7, name: "Tuba")])
    }

    @Test("without titles too, and one part stays one part")
    func withoutTitles() {
        #expect(parts([first("Flute 1", title: false), later("Flute 1 : 2"), first(nil, title: false), later("Oboe : 2")])
            == [SuggestedPart(startPage: 0, name: "Flute 1"), SuggestedPart(startPage: 2, name: "Oboe")])
        #expect(parts([first(nil), later("Tenor Sax 2 : 2"), later("Tenor Sax 2 : 3")])
            == [SuggestedPart(startPage: 0, name: "Tenor Saxophone 2")])
    }

    @Test("an instrument ScoreSort doesn't know is named as printed, once two pages agree")
    func unknownInstrument() {
        let known = [first("Piccolo"), later("Piccolo : 2")]
        #expect(parts(known + [first(nil), later("Tam-Tam : 2"), later("Tam-Tam : 3")]).last?.name == "Tam-Tam")
        #expect(parts(known + [first(nil), later("Ivxq~ : 2")]).last?.name == "")
    }

    @Test("a clef in brackets isn't a cue, and Clarinet in E flat is the E flat clarinet")
    func clefsAndKeys() {
        #expect(!isBracketedLine("Euphonium (T.C.)") && !isBracketedLine("Baritone (Treble Clef)"))
        #expect(isBracketedLine("(T.C.)") && isBracketedLine("play (Flute)") && isBracketedLine("(Bass Clar.)"))
        for text in ["Clarinet in Eb", "Clarinet in EL", "Clarinet in E›"] {
            #expect(readParts([[line(text, y: 0.06)]], order: band).pageNames == ["Eb Clarinet"], "\(text)")
        }
        #expect(readParts([[line("Clarinet in Bb 2", y: 0.06)]], order: band).pageNames == ["Clarinet 2"])
    }

    @Test("a second reading fills the gaps upside-down lines leave, and nothing else")
    func secondReading() {
        let kept = [line("Xerxes", x: 0.45, y: 0.06)]
        var flipped = line("eqUL", y: 0.2); flipped.isUpsideDown = true
        let again = [line("Tuba", y: 0.06), line("Xerxas", x: 0.46, y: 0.061), flipped]
        #expect(addingLines(again, to: kept).map(\.text) == ["Xerxes", "Tuba"])
    }
}

// MARK: - One part per file (Bulk Part Rename's Suggest Names)

@MainActor
@Suite("Part recognition: a name for each file")
struct FilePartNameTests {
    private let band = InstrumentOrders.defaultOrders["band"]!

    private func page(_ name: String?, title: String = "Trumpet Voluntary") -> [RecognizedLine] {
        [line(title, x: 0.4, y: 0.03, h: 0.03)] + (name.map { [line($0, y: 0.08)] } ?? [])
    }

    @Test("the title the files share is never the name, misread or not")
    func sharedTitle() {
        let names = filePartNames(firstPages: [page("Flute 1"), page("Clarinet 2"), page(nil), page("Tuba", title: "Trumpet Volumtary"),
                                               page(nil, title: "Trumpat Voluntary")],
                                  secondPages: [], order: band)
        #expect(names == ["Flute 1", "Clarinet 2", nil, "Tuba", nil])
    }

    @Test("several parts with the same name keep it")
    func sameName() {
        let files = ["Flute", "Percussion", "Oboe", "Percussion", "Tuba", "Horn", "Percussion", "Bassoon"].map { page($0) }
        #expect(filePartNames(firstPages: files, secondPages: [], order: band)
            == ["Flute", "Percussion", "Oboe", "Percussion", "Tuba", "Horn", "Percussion", "Bassoon"])
    }

    @Test("a first page without a name is named from its second")
    func secondPage() {
        let staves = ["Flute", "Clarinet", "Alto Sax", "Trumpet"].enumerated().map { i, s in line(s, y: 0.1 + CGFloat(i) * 0.05, h: 0.012) }
        let names = filePartNames(firstPages: [page(nil), page(nil), nil, page("Oboe"), page(nil)],
                                  secondPages: [[line("Trumpet 3 : 2", y: 0.04)], staves, [line("Horn : 2", y: 0.04)],
                                                [line("Tuba : 2", y: 0.04)], [line("Bass Clarinet", y: 0.08)]],
                                  order: band)
        // The last is a doubling, not a header, so it names nothing.
        #expect(names == ["Trumpet 3", "Score", "Horn", "Oboe", nil])
    }

    @Test("Suggest Names answers for the blank files, reading a second page only where it must")
    func run() async throws {
        let folder = temporaryFolder("suggestnames")
        let documents = try ["a", "b", "c"].map { name in
            let url = folder.appendingPathComponent("\(name).pdf")
            writeDrawnPDF(pages: 2, size: CGSize(width: 595, height: 842), to: url)
            return try #require(PDFDocument(url: url))
        }
        var reads: [Int] = []
        let suggestion = PartNameSuggestion(readPages: { pages, _, progress in
            reads.append(pages.count)
            progress(pages.count)
            return reads.count == 1 ? [page("Flute"), page("Oboe"), page(nil)] : [[line("Tuba : 2", y: 0.04)]]
        })
        #expect(await suggestion.names(for: [0, 2], in: documents, order: band) == [0: "Flute", 2: "Tuba"])
        #expect(reads == [3, 1])
        #expect(suggestion.state == .filled([0: "Flute", 2: "Tuba"], unread: 0))

        // Cancelled part-way: nothing comes back, and it's offered again.
        var cancelling: PartNameSuggestion!
        cancelling = PartNameSuggestion(readPages: { pages, _, _ in cancelling.reset(); return pages.map { _ in page("Flute") } })
        #expect(await cancelling.names(for: [0], in: documents, order: band) == nil)
        #expect(cancelling.state == .offered)
    }

    @Test("the bar says what was filled in, and what wasn't")
    func summary() {
        #expect(SuggestNamesBar.summary(filled: 1, unread: 0).hasPrefix("Filled in 1 name."))
        #expect(SuggestNamesBar.summary(filled: 24, unread: 2).hasSuffix("2 couldn\u{2019}t be read and are still blank."))
        #expect(SuggestNamesBar.summary(filled: 0, unread: 3).contains("couldn\u{2019}t read any"))
    }
}
