//
//  InstrumentDetectionTests.swift
//  ScoreSortTests
//
//  Instrument detection in file names (`Logic/InstrumentNames.swift`).
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Instrument Detection
// Tests for RenamerManager.detectInstrument(in:)
// This is the core logic of the Renamer tab — it matches instrument names in
// filenames and returns the instrument's position in the ordering list.

@Suite("Instrument Detection")
struct InstrumentDetectionTests {

    // Each test creates a fresh manager and sets a small custom order so
    // we're testing the detection logic in isolation, not the full instrument list.

    @Test func detectsSimpleInstrument() {
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute", "clarinet", "trumpet"]
        let result = manager.detectInstrument(in: "Flute Part.pdf")
        #expect(result != nil)
        #expect(result?.1 == "flute")
    }

    @Test func detectionIsCaseInsensitive() {
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute"]
        // Filename is mixed case; instrument list is lowercase
        #expect(manager.detectInstrument(in: "FLUTE 1.pdf") != nil)
        #expect(manager.detectInstrument(in: "Flute.pdf") != nil)
    }

    @Test func returnsNilWhenNoMatch() {
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute", "clarinet"]
        #expect(manager.detectInstrument(in: "Untitled Score.pdf") == nil)
    }

    @Test func returnsLeftmostMatchNotLongest() {
        // "Baritone BC Bassoon.pdf" — baritone appears before bassoon,
        // so baritone should win even though both match.
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["baritone", "bassoon"]
        let result = manager.detectInstrument(in: "Baritone BC Bassoon.pdf")
        #expect(result?.1 == "baritone")
    }

    @Test func longerInstrumentBeatsSubstring() {
        // "Bass Clarinet Part.pdf" — both "clarinet" and "bass clarinet" match,
        // but the length-sort means "bass clarinet" is tried first and wins
        // because it appears at the same (or earlier) position.
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["clarinet", "bass clarinet"]
        let result = manager.detectInstrument(in: "Bass Clarinet Part.pdf")
        #expect(result?.1 == "bass clarinet")
    }

    @Test func orderIndexReflectsCustomList() {
        // The returned index should be the position in customInstrumentOrder,
        // which is used to sort files into the right score order.
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute", "oboe", "clarinet"]
        let fluteResult = manager.detectInstrument(in: "Flute.pdf")
        let clarResult  = manager.detectInstrument(in: "Clarinet.pdf")
        let fluteIndex  = try! #require(fluteResult).0
        let clarIndex   = try! #require(clarResult).0
        #expect(fluteIndex < clarIndex)
    }
}
