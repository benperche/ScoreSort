//
//  PresetMatchingTests.swift
//  ScoreSortTests
//
//  Matching preset parts to files: roman numerals, numbered bases, qualifiers, renumbering
//  (`Logic/PresetMatching.swift`, `Logic/InstrumentNames.swift`).
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Roman Numeral Normalisation Tests
@Suite("Roman numeral normalisation")
struct RomanNumeralTests {
    @Test("leaves plain strings unchanged")
    func noChange() {
        #expect(normalizeRomanNumerals("flute") == "flute")
        #expect(normalizeRomanNumerals("celli") == "celli")   // no space before i
        #expect(normalizeRomanNumerals("violin") == "violin")
    }

    @Test("converts trailing I II III IV")
    func converts() {
        #expect(normalizeRomanNumerals("violin i")   == "violin 1")
        #expect(normalizeRomanNumerals("violin ii")  == "violin 2")
        #expect(normalizeRomanNumerals("violin iii") == "violin 3")
        #expect(normalizeRomanNumerals("violin iv")  == "violin 4")
    }

    @Test("IV is matched before I")
    func ivBeforeI() {
        // If I were checked first "violin iv" would become "violin 1v"
        #expect(normalizeRomanNumerals("violin iv") == "violin 4")
    }
}

// MARK: - Numbered Base Tests
@Suite("numberedBase helper")
struct NumberedBaseTests {
    @Test("arabic numerals")
    func arabic() {
        #expect(numberedBase(of: "Flute 1") == "flute")
        #expect(numberedBase(of: "Clarinet 3") == "clarinet")
    }

    @Test("roman numerals")
    func roman() {
        #expect(numberedBase(of: "Violin I")  == "violin")
        #expect(numberedBase(of: "Violin II") == "violin")
    }

    @Test("returns nil for unnumbered names")
    func unnumbered() {
        #expect(numberedBase(of: "Tuba") == nil)
        #expect(numberedBase(of: "Bass Clarinet") == nil)
    }
}

// MARK: - Preset part matching (qualifier-aware)
@Suite("presetPartMatches")
struct PresetPartMatchesTests {
    @Test("plain substring still matches")
    func plain() {
        #expect(presetPartMatches(part: "clarinet", in: "clarinet"))
        #expect(presetPartMatches(part: "clarinet", in: "bb clarinet"))          // key isn't a qualifier
        #expect(presetPartMatches(part: "flute", in: "smith - flute"))
        #expect(presetPartMatches(part: "clarinet 1", in: "clarinet 1"))
    }

    @Test("generic root does not match a more specific instrument")
    func rejectsQualified() {
        #expect(!presetPartMatches(part: "clarinet", in: "bass clarinet"))
        #expect(!presetPartMatches(part: "clarinet", in: "contrabass clarinet"))
        #expect(!presetPartMatches(part: "saxophone", in: "alto saxophone"))
        #expect(!presetPartMatches(part: "saxophone", in: "tenor saxophone"))
        #expect(!presetPartMatches(part: "horn", in: "english horn"))
        #expect(!presetPartMatches(part: "trombone", in: "bass trombone"))
        #expect(!presetPartMatches(part: "guitar", in: "bass guitar"))
    }

    @Test("qualified part matches its own qualified file")
    func qualifiedMatchesItself() {
        #expect(presetPartMatches(part: "bass clarinet", in: "bass clarinet"))
        #expect(presetPartMatches(part: "alto saxophone", in: "smith - alto saxophone"))
        // A bass-clarinet part must not leak onto a contrabass clarinet file.
        #expect(!presetPartMatches(part: "bass clarinet", in: "contrabass clarinet"))
    }

    @Test("empty part never matches")
    func empty() {
        #expect(!presetPartMatches(part: "", in: "clarinet"))
    }

    // ── Instrument-identity power reused from the splitter ──────────────────

    @Test("saxophone abbreviations and reversed word order")
    func saxAliases() {
        // Full name preset ↔ abbreviated file (the direction that used to fail).
        #expect(presetPartMatches(part: "alto saxophone", in: "smith - alto sax"))
        #expect(presetPartMatches(part: "alto sax", in: "smith - alto saxophone 1"))
        // Reversed word order.
        #expect(presetPartMatches(part: "sax alto 1", in: "concerto - alto saxophone 1"))
        // Tenor sax stays distinct from a generic "Saxophone" part.
        #expect(!presetPartMatches(part: "saxophone", in: "tenor saxophone"))
    }

    @Test("instrument aliases")
    func aliases() {
        #expect(presetPartMatches(part: "french horn 2", in: "sym - horn 2"))
        #expect(presetPartMatches(part: "horn 2", in: "sym - french horn 2"))
        #expect(presetPartMatches(part: "clarinet 1", in: "march - bb clarinet 1"))
        #expect(presetPartMatches(part: "violin 1", in: "piece - vln 1"))
        #expect(presetPartMatches(part: "english horn", in: "piece - cor anglais"))
        // A qualified variant must not fall through to the plain root.
        #expect(!presetPartMatches(part: "alto clarinet", in: "piece - clarinet 1"))
    }

    // ── Euphonium/baritone: clef matters for which part is printed ──────────

    @Test("BC part matches only a bass-clef file, never treble")
    func euphoniumClef() {
        #expect(presetPartMatches(part: "euphonium bc", in: "grade 2 - euphonium bc"))
        #expect(presetPartMatches(part: "euphonium bc", in: "grade 2 - euphonium bass clef"))
        // Same instrument spelled "Baritone" by the publisher — still a BC match.
        #expect(presetPartMatches(part: "euphonium bc", in: "grade 2 - baritone bc"))
        // The whole point: a BC preset entry must NOT grab the treble-clef file.
        #expect(!presetPartMatches(part: "euphonium bc", in: "grade 2 - euphonium tc"))
        #expect(!presetPartMatches(part: "euphonium bc", in: "grade 2 - baritone tc"))
    }

    @Test("TC part matches only a treble-clef file")
    func euphoniumTrebleClef() {
        #expect(presetPartMatches(part: "euphonium tc", in: "grade 2 - euphonium tc"))
        #expect(!presetPartMatches(part: "euphonium tc", in: "grade 2 - euphonium bc"))
    }

    @Test("bare euphonium part matches either clef's file")
    func bareEuphonium() {
        #expect(presetPartMatches(part: "euphonium", in: "grade 2 - euphonium bc"))
        #expect(presetPartMatches(part: "euphonium", in: "grade 2 - euphonium tc"))
        #expect(presetPartMatches(part: "euphonium", in: "grade 2 - euphonium"))
    }
}

// MARK: - Renumber After Deletion Tests
@Suite("renumberAfterDeletion")
struct RenumberAfterDeletionTests {
    @Test("strips number from sole arabic survivor")
    func arabic() {
        let parts = [PresetPart(name: "Flute 1", copies: 1)]
        let result = renumberAfterDeletion(parts)
        #expect(result[0].name == "Flute")
    }

    @Test("strips numeral from sole roman-numeral survivor")
    func roman() {
        let parts = [PresetPart(name: "Violin I", copies: 1)]
        let result = renumberAfterDeletion(parts)
        #expect(result[0].name == "Violin")
    }

    @Test("leaves pair untouched")
    func pair() {
        let parts = [PresetPart(name: "Horn 1", copies: 1),
                     PresetPart(name: "Horn 2", copies: 1)]
        let result = renumberAfterDeletion(parts)
        #expect(result.map(\.name) == ["Horn 1", "Horn 2"])
    }

    @Test("preserves capitalisation of survivor")
    func capitalisation() {
        let parts = [PresetPart(name: "Alto Saxophone 1", copies: 1)]
        let result = renumberAfterDeletion(parts)
        #expect(result[0].name == "Alto Saxophone")
    }
}
