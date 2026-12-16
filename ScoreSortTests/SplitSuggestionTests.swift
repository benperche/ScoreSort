//
//  SplitSuggestionTests.swift
//  ScoreSortTests
//
//  Split Step 2's name suggestions: ensemble inference, numbered parts, the jazz sequence,
//  display names, where the dropdown starts, typed-only suggestions.
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Split-stage ensemble inference (only high-confidence: strings → orchestra)

@Suite("Split ensemble inference")
struct SplitEnsembleInferenceTests {

    @Test("Flute alone is ambiguous (band vs orchestra) — no inference")
    func fluteAloneDoesNotInfer() {
        #expect(inferredSplitSuggestionEnsemble(["Flute"]) == nil)
    }

    @Test("A bowed-string part anywhere in the list infers orchestra")
    func stringsInferOrchestra() {
        #expect(inferredSplitSuggestionEnsemble(["Flute", "Oboe", "Violin 1"]) == .orchestra)
        #expect(inferredSplitSuggestionEnsemble(["Cello"]) == .orchestra)
        #expect(inferredSplitSuggestionEnsemble(["Viola"]) == .orchestra)
    }

    @Test("First part a saxophone infers jazz")
    func saxFirstInfersJazz() {
        #expect(inferredSplitSuggestionEnsemble(["Alto Sax 1", "Tenor Sax", "Trumpet"]) == .jazz)
        #expect(inferredSplitSuggestionEnsemble(["Baritone Saxophone"]) == .jazz)
    }

    @Test("A sax later in the list (after flute) is not a jazz signal")
    func saxNotFirstDoesNotInferJazz() {
        // Standard wind band: flute leads, saxes appear mid-list.
        #expect(inferredSplitSuggestionEnsemble(["Flute", "Clarinet", "Alto Saxophone"]) == nil)
    }

    @Test("Strings win even when a sax is present")
    func stringsTakePriorityOverSax() {
        #expect(inferredSplitSuggestionEnsemble(["Alto Sax", "Violin 1"]) == .orchestra)
    }

    @Test("Leading blank names are skipped when finding the first part")
    func skipsLeadingBlanks() {
        #expect(inferredSplitSuggestionEnsemble(["", "  ", "Soprano Sax"]) == .jazz)
    }

    @Test("Detection is case-insensitive")
    func caseInsensitive() {
        #expect(inferredSplitSuggestionEnsemble(["VIOLIN II"]) == .orchestra)
        #expect(inferredSplitSuggestionEnsemble(["ALTO SAX"]) == .jazz)
    }

    @Test("Ambiguous band instruments alone do not infer")
    func ambiguousInstrumentsDoNotInfer() {
        // Electric bass, drum set, brass all appear in modern wind bands too.
        #expect(inferredSplitSuggestionEnsemble(["Trumpet in Bb", "Trombone", "Electric Bass", "Drum Set"]) == nil)
    }

    @Test("Jazz upright 'string bass' / 'double bass' alone is not an orchestra signal")
    func uprightBassIsNotOrchestra() {
        #expect(inferredSplitSuggestionEnsemble(["Trumpet", "String Bass"]) == nil)
        #expect(inferredSplitSuggestionEnsemble(["Double Bass"]) == nil)
    }

    @Test("Empty input infers nothing")
    func emptyInfersNothing() {
        #expect(inferredSplitSuggestionEnsemble([]) == nil)
        #expect(inferredSplitSuggestionEnsemble([""]) == nil)
    }
}

// MARK: - Split naming: numbered-part progression

@Suite("Split numbered-part suggestions")
struct SplitNumberedSuggestionTests {

    @Test("Typical part counts (educational + jazz)")
    func typicalCounts() {
        // Band (concert/wind band): 3 trumpets, 1 tenor sax, 3 trombones.
        #expect(splitSuggestionTypicalPartCount("Trumpet", ensemble: .band) == 3)
        #expect(splitSuggestionTypicalPartCount("Tenor Saxophone", ensemble: .band) == 1)
        #expect(splitSuggestionTypicalPartCount("Trombone", ensemble: .band) == 3)
        #expect(splitSuggestionTypicalPartCount("Alto Saxophone", ensemble: .band) == 2)
        #expect(splitSuggestionTypicalPartCount("Baritone Saxophone", ensemble: .band) == 1)
        #expect(splitSuggestionTypicalPartCount("Bass Trombone", ensemble: .band) == 1)
        #expect(splitSuggestionTypicalPartCount("Flute", ensemble: .band) == 2)
        #expect(splitSuggestionTypicalPartCount("Tuba", ensemble: .band) == 1)
        // Jazz big band: 4 trumpets, 2 tenor saxes, 4 trombones.
        #expect(splitSuggestionTypicalPartCount("Trumpet", ensemble: .jazz) == 4)
        #expect(splitSuggestionTypicalPartCount("Tenor Saxophone", ensemble: .jazz) == 2)
        #expect(splitSuggestionTypicalPartCount("Trombone", ensemble: .jazz) == 4)
        // Default (no ensemble) is band.
        #expect(splitSuggestionTypicalPartCount("Trumpet") == 3)
    }

    @Test("Unknown instrument falls back to 2")
    func unknownFallsBackToTwo() {
        #expect(splitSuggestionTypicalPartCount("Theremin") == 2)
    }

    // A minimal score-order list covering the relevant boundaries.
    private let names = ["Trombone", "Bass Trombone", "Tuba", "Violin", "Viola"]

    @Test("Crossing from the last trombone to a single-part Bass Trombone is bare (no '1')")
    func crossToSinglePartIsBare() {
        // Trombone typical is now 4, so "Trombone 4" rolls over to Bass Trombone.
        let s = splitSuggestionStartingNumberedName(prevSuffix: "Trombone 4", instrumentNames: names)
        #expect(s == "Bass Trombone")
    }

    @Test("Crossing into a multi-part instrument keeps the '1'")
    func crossToMultiPartKeepsOne() {
        // Bass Trombone (1) rolls over to Tuba (1) — bare — and Tuba would roll to Violin (3) → "Violin 1".
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Tuba 1", instrumentNames: names) == "Violin 1")
    }

    @Test("Crossing from a single-part instrument to another single-part is bare")
    func crossSingleToSingleIsBare() {
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Bass Trombone 1", instrumentNames: names) == "Tuba")
    }

    @Test("Below the typical count does not cross the boundary")
    func belowTypicalDoesNotCross() {
        // "Trombone 2" is below the new typical of 4, so no cross-boundary suggestion.
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Trombone 2", instrumentNames: names) == nil)
    }

    @Test("Single-part clarinets are 1 (Alto Clarinet after Clarinet 3 is bare)")
    func singlePartClarinets() {
        #expect(splitSuggestionTypicalPartCount("Alto Clarinet") == 1)
        #expect(splitSuggestionTypicalPartCount("Eb Clarinet") == 1)
        let clarinets = ["Eb Clarinet", "Clarinet", "Alto Clarinet", "Bass Clarinet"]
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Clarinet 3", instrumentNames: clarinets) == "Alto Clarinet")
    }

    @Test("Crossing skips same-instrument aliases (Alto Saxophone 2 → Tenor Saxophone 1 in jazz)")
    func crossSkipsAliases() {
        // The list has several Alto-sax aliases in a row, as the real instrument list does.
        let saxes = ["Alto Saxophone", "Sax Alto", "Alto Sax", "Tenor Saxophone", "Tenor Sax"]
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Alto Saxophone 2", instrumentNames: saxes, ensemble: .jazz) == "Tenor Saxophone 1")
    }

    @Test("Band has a single tenor sax: Alto Saxophone 2 → bare Tenor Saxophone")
    func bandTenorSaxIsBare() {
        let saxes = ["Alto Saxophone", "Tenor Saxophone", "Baritone Saxophone"]
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Alto Saxophone 2", instrumentNames: saxes, ensemble: .band) == "Tenor Saxophone")
    }

    @Test("Trumpet count is ensemble-specific: band 'Trumpet 3' crosses, jazz does not")
    func trumpetCountByEnsemble() {
        let brass = ["Trumpet", "Horn", "Trombone"]
        // Band: 3rd trumpet is the last → crosses to Horn (4 parts → "Horn 1").
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Trumpet 3", instrumentNames: brass, ensemble: .band) == "Horn 1")
        // Jazz: a 4th trumpet is expected, so "Trumpet 3" does not cross yet.
        #expect(splitSuggestionStartingNumberedName(prevSuffix: "Trumpet 3", instrumentNames: brass, ensemble: .jazz) == nil)
    }
}

// MARK: - Jazz suggestion sequence (curated order, end-to-end)

@Suite("Jazz suggestion sequence")
struct JazzSuggestionSequenceTests {
    let jazz = splitSuggestionOrder(for: .jazz)

    private func next(_ prev: String) -> String? {
        splitSuggestionStartingNumberedName(prevSuffix: prev, instrumentNames: jazz, ensemble: .jazz)
    }

    @Test("curated jazz order leads with the saxes and has no solo/alias pollution")
    func cleanOrder() {
        #expect(jazz.first == "Alto Saxophone")
        #expect(!jazz.contains { $0.lowercased().contains("solo") })
    }

    @Test("Alto 2 → Tenor 1")
    func altoToTenor() { #expect(next("Alto Saxophone 2") == "Tenor Saxophone 1") }

    @Test("Tenor 2 → Baritone Saxophone (single)")
    func tenorToBari() { #expect(next("Tenor Saxophone 2") == "Baritone Saxophone") }

    @Test("bare Baritone Saxophone → Trumpet 1")
    func bariToTrumpet() { #expect(next("Baritone Saxophone") == "Trumpet 1") }

    @Test("Trumpet 4 → Trombone 1")
    func trumpetToTrombone() { #expect(next("Trumpet 4") == "Trombone 1") }

    @Test("Trombone 4 → Guitar (single)")
    func tromboneToGuitar() { #expect(next("Trombone 4") == "Guitar") }

    @Test("Guitar → Piano (rhythm section stays single)")
    func guitarToPiano() { #expect(next("Guitar") == "Piano") }

    @Test("Trumpet 3 does not cross in jazz (a 4th is expected)")
    func trumpet3NoCross() { #expect(next("Trumpet 3") == nil) }

    @Test("solo options exist for jazz but stay out of the walk order")
    func soloOptionsAvailableButNotInWalk() {
        let solos = splitSuggestionExtraOptions(for: .jazz)
        #expect(solos.contains("Solo Alto Saxophone"))
        #expect(solos.contains("Solo Trumpet"))
        // …but they must never be part of the auto-next order.
        #expect(!jazz.contains { $0.lowercased().hasPrefix("solo") })
        // Band has no solo options.
        #expect(splitSuggestionExtraOptions(for: .band).isEmpty)
    }

    @Test("after a solo, suggest the plain instrument at part 1")
    func afterSoloSuggestsNumbered() {
        #expect(splitSuggestionAfterSolo(prev: "Solo Alto Sax", instrumentNames: jazz, ensemble: .jazz) == "Alto Saxophone 1")
        #expect(splitSuggestionAfterSolo(prev: "Solo Trumpet", instrumentNames: jazz, ensemble: .jazz) == "Trumpet 1")
        // Non-instrument solo ("Solo Eb") and non-solo names return nil.
        #expect(splitSuggestionAfterSolo(prev: "Solo Eb", instrumentNames: jazz, ensemble: .jazz) == nil)
        #expect(splitSuggestionAfterSolo(prev: "Alto Sax 1", instrumentNames: jazz, ensemble: .jazz) == nil)
    }
}

// MARK: - Preferred instrument display name (full sax names in suggestions)

@Suite("Preferred instrument display name")
struct PreferredInstrumentNameTests {

    @Test func canonicalisesSaxFamilyToFullNames() {
        #expect(preferredInstrumentDisplayName("Alto Sax") == "Alto Saxophone")
        #expect(preferredInstrumentDisplayName("alto saxophone") == "Alto Saxophone")
        #expect(preferredInstrumentDisplayName("Sax Alto") == "Alto Saxophone")
        #expect(preferredInstrumentDisplayName("Special Alto Sax") == "Alto Saxophone")
        #expect(preferredInstrumentDisplayName("Tenor Sax") == "Tenor Saxophone")
        #expect(preferredInstrumentDisplayName("Bari Sax") == "Baritone Saxophone")
        #expect(preferredInstrumentDisplayName("Baritone Saxophone") == "Baritone Saxophone")
        #expect(preferredInstrumentDisplayName("Sop Sax") == "Soprano Saxophone")
        #expect(preferredInstrumentDisplayName("Bass Sax") == "Bass Saxophone")
    }

    @Test func leavesNonSaxNamesUnchanged() {
        for name in ["Flute", "Clarinet", "Bass Clarinet", "Eb Clarinet", "Trumpet", "Horn in F"] {
            #expect(preferredInstrumentDisplayName(name) == name)
        }
    }

    @Test func canonicalisesBaritoneEuphoniumClefs() {
        for n in ["Baritone BC", "Baritone B.C.", "Baritone Bass Clef"] {
            #expect(preferredInstrumentDisplayName(n) == "Baritone BC")
        }
        for n in ["Baritone TC", "Baritone T.C.", "Baritone Treble Clef"] {
            #expect(preferredInstrumentDisplayName(n) == "Baritone TC")
        }
        #expect(preferredInstrumentDisplayName("Euphonium BC") == "Euphonium BC")
        #expect(preferredInstrumentDisplayName("Euphonium Treble Clef") == "Euphonium TC")
        #expect(preferredInstrumentDisplayName("Baritone") == "Baritone")
        #expect(preferredInstrumentDisplayName("Euphonium") == "Euphonium")
    }

    @Test func baritoneSaxIsSaxNotBrass() {
        // The bari *sax* must stay a saxophone, distinct from the baritone (euphonium) brass.
        #expect(preferredInstrumentDisplayName("Baritone Sax") == "Baritone Saxophone")
        #expect(preferredInstrumentDisplayName("Bari Sax") == "Baritone Saxophone")
        #expect(instrumentIdentityKey("Baritone Saxophone") != instrumentIdentityKey("Baritone BC"))
    }

    @Test func baritoneAndEuphoniumShareIdentity() {
        // Same instrument (euphonium = baritone horn) — so suggestions don't offer both.
        #expect(instrumentIdentityKey("Baritone BC") == instrumentIdentityKey("Euphonium BC"))
        #expect(instrumentIdentityKey("Baritone") == instrumentIdentityKey("Euphonium"))
    }

    @Test func clefCompanionPairsBcAndTc() {
        #expect(clefCompanion(for: "Baritone BC") == "Baritone TC")
        #expect(clefCompanion(for: "Baritone Bass Clef") == "Baritone TC")   // canonicalised
        #expect(clefCompanion(for: "Euphonium TC") == "Euphonium BC")
        #expect(clefCompanion(for: "Tenor Saxophone") == nil)
        #expect(clefCompanion(for: "Flute") == nil)
    }

    @Test func collapsesPureSpellingVariants() {
        for n in ["Drums", "Drum Set", "Drumset", "Drum Kit", "Drumkit"] {
            #expect(preferredInstrumentDisplayName(n) == "Drums")
        }
        #expect(preferredInstrumentDisplayName("Vibes") == "Vibraphone")
        #expect(preferredInstrumentDisplayName("Mallets") == "Mallet Percussion")
        #expect(preferredInstrumentDisplayName("Cor Anglais") == "English Horn")
        // A snare/bass drum is its own instrument, not the drum kit.
        #expect(preferredInstrumentDisplayName("Bass Drum") == "Bass Drum")
        #expect(preferredInstrumentDisplayName("Snare Drum") == "Snare Drum")
    }

    @Test func combinedLowBrassPartLeftAsWritten() {
        #expect(preferredInstrumentDisplayName("Trombone Baritone Bassoon") == "Trombone Baritone Bassoon")
        // Its own instrument — not folded into baritone/euphonium by the substring rule.
        #expect(instrumentIdentityKey("Trombone Baritone Bassoon") != instrumentIdentityKey("Baritone BC"))
        #expect(preferredInstrumentDisplayName("Bassoon") == "Bassoon")   // plain bassoon unaffected
    }

    @Test func clarinetTranspositionsShareTheClarinetIdentity() {
        // Bb/A clarinet count as clarinet, so after them the walk rolls on (not more clarinets).
        #expect(instrumentIdentityKey("Clarinet in A") == instrumentIdentityKey("Clarinet"))
        #expect(instrumentIdentityKey("Clarinet in Bb") == instrumentIdentityKey("Clarinet"))
        // …but bass/Eb clarinet are genuinely different instruments.
        #expect(instrumentIdentityKey("Bass Clarinet") != instrumentIdentityKey("Clarinet"))
        #expect(instrumentIdentityKey("Eb Clarinet") != instrumentIdentityKey("Clarinet"))
    }
}

// MARK: - Next suggestion index (dropdown rotation start)

@Suite("Next suggestion index")
struct NextSuggestionIndexTests {

    func name(_ order: [String], after prev: String, used: Set<String> = []) -> String? {
        nextSuggestionIndex(after: prev, in: order, usedKeys: used).map { order[$0] }
    }

    @Test("Skips same-instrument aliases to the next distinct instrument")
    func skipsAliases() {
        let order = ["Alto Saxophone", "Sax Alto", "Tenor Saxophone", "Saxophone Tenor", "Sax Tenor", "Baritone Saxophone"]
        #expect(name(order, after: "Tenor Saxophone") == "Baritone Saxophone")
    }

    @Test("After bass clarinet, offers a not-yet-used bassoon")
    func bassoonAfterBassClarinet() {
        let order = ["Bassoon", "Eb Clarinet", "Clarinet", "Bass Clarinet", "Alto Saxophone"]
        #expect(name(order, after: "Bass Clarinet") == "Bassoon")
    }

    @Test("If bassoon was already used, bass clarinet rolls on normally")
    func bassoonAlreadyUsed() {
        let order = ["Bassoon", "Eb Clarinet", "Clarinet", "Bass Clarinet", "Alto Saxophone"]
        #expect(name(order, after: "Bass Clarinet", used: ["bassoon"]) == "Alto Saxophone")
    }

    @Test("Unrecognised previous instrument yields nil (caller falls through)")
    func unrecognisedYieldsNil() {
        let order = ["Flute", "Oboe", "Clarinet"]
        #expect(nextSuggestionIndex(after: "Theremin", in: order, usedKeys: []) == nil)
    }

    @Test("Baritone (= euphonium) rolls on to tuba, skipping both clefs and euphonium")
    func baritoneRollsToTuba() {
        let order = ["Trombone", "Baritone BC", "Baritone TC", "Euphonium BC", "Euphonium TC", "Tuba"]
        #expect(name(order, after: "Baritone TC") == "Tuba")
    }
}

@MainActor
@Suite("Split typed-only suggestions")
struct SplitTypedOnlySuggestionTests {

    private let added = ["Flute Oboe", "F Horn", "Eb Horn", "Tuned Percussion", "Vocal"]

    @Test("every ensemble offers the typed-only names while typing")
    func offeredEverywhere() {
        for ensemble in [EnsembleType.band, .jazz, .orchestra] {
            let typed = splitSuggestionTypedOptions(for: ensemble, alreadyOffered: [])
            for name in added { #expect(typed.contains(name), "\(ensemble): \(name)") }
        }
        // Jazz keeps its solo options first.
        #expect(splitSuggestionTypedOptions(for: .jazz, alreadyOffered: []).first == "Solo Alto Saxophone")
    }

    @Test("they're never suggested as the next part")
    func notInTheWalk() {
        for ensemble in [EnsembleType.band, .jazz, .orchestra] {
            let walk = Set(splitSuggestionOrder(for: ensemble).map { $0.lowercased() })
            for name in ["Flute Oboe", "Tuned Percussion", "Eb Horn"] {
                #expect(!walk.contains(name.lowercased()), "\(ensemble): \(name)")
            }
        }
    }

    @Test("a name the list already has isn't offered twice")
    func noDuplicates() {
        let typed = splitSuggestionTypedOptions(for: .band, alreadyOffered: ["Vocal", "Horn"])
        #expect(!typed.contains("Vocal"))
        #expect(typed.contains("F Horn"))
        #expect(Set(typed).count == typed.count)
    }
}
