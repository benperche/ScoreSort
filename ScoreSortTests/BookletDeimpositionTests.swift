//
//  BookletDeimpositionTests.swift
//  ScoreSortTests
//
//  Undoing booklet scan order (Fix Booklet Order): the page orders and candidates
//  (`Logic/SplitLogic.swift`).
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Booklet Deimposition Math

// Tests for coverFirstFrontBackOrder, innerFirstFrontBackOrder, and bookletCandidates.
// These are pure functions with no dependencies on PDFKit or app state — the fastest
// tests in the suite.

@Suite("Booklet deimposition — coverFirstFrontBackOrder")
struct CoverFirstFrontBackOrderTests {

    // ── Correctness for small known cases ─────────────────────────────────

    @Test("N=4 matches user-reported scan order 4-1-2-3")
    func n4MatchesReportedOrder() {
        // User reports: pages come out as scan[4,1,2,3].
        // order[readingPos] = scanPos should be [1,2,3,0] so that
        // reading[0]=scan1=page1, reading[3]=scan0=page4.
        #expect(coverFirstFrontBackOrder(n: 4) == [1, 2, 3, 0])
    }

    @Test("N=8 produces the expected reordering")
    func n8ExpectedOrder() {
        #expect(coverFirstFrontBackOrder(n: 8) == [1, 2, 5, 6, 7, 4, 3, 0])
    }

    @Test("N=12 is a valid permutation")
    func n12IsValidPermutation() {
        let order = coverFirstFrontBackOrder(n: 12)
        #expect(order.count == 12)
        #expect(Set(order) == Set(0..<12))   // all indices present exactly once
    }

    @Test("N=16 is a valid permutation")
    func n16IsValidPermutation() {
        let order = coverFirstFrontBackOrder(n: 16)
        #expect(order.count == 16)
        #expect(Set(order) == Set(0..<16))
    }

    // ── Edge cases / guard conditions ─────────────────────────────────────

    @Test("n=0 returns empty")
    func n0ReturnsEmpty() {
        #expect(coverFirstFrontBackOrder(n: 0).isEmpty)
    }

    @Test("n=3 (not a multiple of 4) returns empty")
    func nonMultipleOf4ReturnsEmpty() {
        #expect(coverFirstFrontBackOrder(n: 3).isEmpty)
    }

    @Test("n=2 (too small) returns empty")
    func tooSmallReturnsEmpty() {
        #expect(coverFirstFrontBackOrder(n: 2).isEmpty)
    }

    @Test("n=6 (multiple of 2 but not 4) returns empty")
    func multipleOf2NotOf4ReturnsEmpty() {
        #expect(coverFirstFrontBackOrder(n: 6).isEmpty)
    }

    // ── Structural property: page 0 in reading order always comes from scan 1 ──

    @Test("Reading page 0 always comes from scan position 1 (cover right side)")
    func firstReadingPageIsAlwaysScanPosition1() {
        for n in stride(from: 4, through: 32, by: 4) {
            let order = coverFirstFrontBackOrder(n: n)
            #expect(order[0] == 1, "Failed for n=\(n)")
        }
    }

    @Test("Last reading page always comes from scan position 0 (cover left side)")
    func lastReadingPageIsAlwaysScanPosition0() {
        for n in stride(from: 4, through: 32, by: 4) {
            let order = coverFirstFrontBackOrder(n: n)
            #expect(order[n - 1] == 0, "Failed for n=\(n)")
        }
    }
}

@Suite("Booklet deimposition — innerFirstFrontBackOrder")
struct InnerFirstFrontBackOrderTests {

    @Test("N=8 is a valid permutation")
    func n8IsValidPermutation() {
        let order = innerFirstFrontBackOrder(n: 8)
        #expect(order.count == 8)
        #expect(Set(order) == Set(0..<8))
    }

    @Test("N=8 differs from cover-first order")
    func n8DiffersFromCoverFirst() {
        let inner   = innerFirstFrontBackOrder(n: 8)
        let cover   = coverFirstFrontBackOrder(n: 8)
        #expect(inner != cover)
    }

    @Test("N=16 is a valid permutation")
    func n16IsValidPermutation() {
        let order = innerFirstFrontBackOrder(n: 16)
        #expect(order.count == 16)
        #expect(Set(order) == Set(0..<16))
    }

    @Test("N=4 (too small for inner-first) returns empty")
    func n4ReturnsEmpty() {
        #expect(innerFirstFrontBackOrder(n: 4).isEmpty)
    }

    @Test("N=7 (not a multiple of 4) returns empty")
    func nonMultipleOf4ReturnsEmpty() {
        #expect(innerFirstFrontBackOrder(n: 7).isEmpty)
    }
}

@Suite("Booklet deimposition — bookletCandidates")
struct BookletCandidatesTests {

    @Test("N=4 returns exactly one candidate (inner-first requires n≥8)")
    func n4ReturnsSingleCandidate() {
        let candidates = bookletCandidates(n: 4)
        #expect(candidates.count == 1)
    }

    @Test("N=8 returns two candidates")
    func n8ReturnsTwoCandidates() {
        let candidates = bookletCandidates(n: 8)
        #expect(candidates.count == 2)
    }

    @Test("N=3 (not a multiple of 4) returns empty")
    func nonMultipleReturnsEmpty() {
        #expect(bookletCandidates(n: 3).isEmpty)
    }

    @Test("Every candidate order is a valid permutation")
    func allOrdersAreValidPermutations() {
        for n in [4, 8, 12, 16] {
            for candidate in bookletCandidates(n: n) {
                #expect(candidate.order.count == n,
                        "Wrong length for n=\(n), candidate '\(candidate.label)'")
                #expect(Set(candidate.order) == Set(0..<n),
                        "Duplicate or out-of-range index for n=\(n), candidate '\(candidate.label)'")
            }
        }
    }

    @Test("First candidate for N=4 matches the known correct order")
    func n4FirstCandidateIsCorrect() {
        let candidates = bookletCandidates(n: 4)
        #expect(candidates.first?.order == [1, 2, 3, 0])
    }

    @Test("Candidates have non-empty labels and descriptions")
    func candidatesHaveLabelsAndDescriptions() {
        for candidate in bookletCandidates(n: 8) {
            #expect(!candidate.label.isEmpty)
            #expect(!candidate.description.isEmpty)
        }
    }
}
