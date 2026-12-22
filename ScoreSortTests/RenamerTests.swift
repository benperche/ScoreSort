//
//  RenamerTests.swift
//  ScoreSortTests
//
//  The Rename tab's logic: manual overrides, scanning folders, folder names in a batch,
//  score-order numbering (`RenamerManager`, `Logic/RenameLogic.swift`).
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Manual Override
// Tests for RenamerManager.setManualOverride(for:number:)
// Manual overrides let the user pin a specific file to a specific number.
// When a conflict arises the existing overrides shift up to make room.

@Suite("Manual Override")
struct ManualOverrideTests {

    @Test func assignsNumberToFile() {
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.setManualOverride(for: "Flute.pdf", number: 3)
        #expect(manager.manualOverrides["Flute.pdf"] == 3)
    }

    @Test func replacesExistingOverrideForSameFile() {
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.setManualOverride(for: "Flute.pdf", number: 3)
        manager.setManualOverride(for: "Flute.pdf", number: 5)
        #expect(manager.manualOverrides["Flute.pdf"] == 5)
        // Should only have one entry for this file
        #expect(manager.manualOverrides.filter { $0.value == 3 }.isEmpty)
    }

    @Test func conflictingNumberShiftsExistingOverride() {
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.setManualOverride(for: "Clarinet.pdf", number: 3)
        // Assigning 3 again for a different file should push Clarinet to 4
        manager.setManualOverride(for: "Flute.pdf", number: 3)
        #expect(manager.manualOverrides["Flute.pdf"] == 3)
        #expect(manager.manualOverrides["Clarinet.pdf"] == 4)
    }

    @Test func conflictShiftsChainOfOverrides() {
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.setManualOverride(for: "File A.pdf", number: 3)
        manager.setManualOverride(for: "File B.pdf", number: 4)
        // Inserting at 3 should push both A and B up
        manager.setManualOverride(for: "File C.pdf", number: 3)
        #expect(manager.manualOverrides["File C.pdf"] == 3)
        #expect(manager.manualOverrides["File A.pdf"] == 4)
        #expect(manager.manualOverrides["File B.pdf"] == 5)
    }
}

// MARK: - Scan Folder
// Tests for the full scanFolder() pipeline, exercised via loadFolder(url:).
// We create real (but empty-content) PDF files in a temp directory so the
// scanner has something to find.

@Suite("Scan Folder")
struct ScanFolderTests {

    // Creates a temporary directory and removes it after each test.
    var tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    // Creates a minimal valid-ish PDF file at the given filename.
    // PDFKit won't choke — the renamer only cares about filenames, not content.
    @discardableResult
    func makePDFFile(named name: String) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        let minimalPDF = "%PDF-1.4\n%%EOF\n"
        try minimalPDF.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test mutating func scoreFileGetsPrefix00() throws {
        try makePDFFile(named: "Score.pdf")
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["score", "flute"]
        manager.loadFolder(url: tempDir)

        let op = try #require(manager.operations.first { $0.originalName == "Score.pdf" })
        #expect(op.newName.hasPrefix("00"))
    }

    @Test mutating func detectedFilesGetSequentialPrefixes() throws {
        try makePDFFile(named: "Flute.pdf")
        try makePDFFile(named: "Clarinet.pdf")
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute", "clarinet"]
        manager.loadFolder(url: tempDir)

        let fluteOp  = try #require(manager.operations.first { $0.originalName == "Flute.pdf" })
        let clarOp   = try #require(manager.operations.first { $0.originalName == "Clarinet.pdf" })
        #expect(fluteOp.newName.hasPrefix("01"))
        #expect(clarOp.newName.hasPrefix("02"))
    }

    @Test mutating func unrecognisedFileIsMarkedUndetected() throws {
        try makePDFFile(named: "Mystery Part.pdf")
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute", "clarinet"]
        manager.loadFolder(url: tempDir)

        let op = try #require(manager.operations.first { $0.originalName == "Mystery Part.pdf" })
        #expect(op.type == .undetected)
    }

    @Test mutating func manualOverrideIsRespected() throws {
        try makePDFFile(named: "Flute.pdf")
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute"]
        manager.loadFolder(url: tempDir)           // load first — as in real usage
        manager.setManualOverride(for: "Flute.pdf", number: 5)

        let op = try #require(manager.operations.first { $0.originalName == "Flute.pdf" })
        #expect(op.newName.hasPrefix("05"))
        #expect(op.type == .manual)
    }

    @Test mutating func alreadyPrefixedFileSkippedInNormalMode() throws {
        try makePDFFile(named: "01 - Flute.pdf")
        let manager = RenamerManager()
        manager.partFolderMode = .off   // not the user's Settings default
        manager.customInstrumentOrder = ["flute"]
        manager.loadFolder(url: tempDir)

        let op = try #require(manager.operations.first { $0.originalName == "01 - Flute.pdf" })
        #expect(op.type == .alreadyPrefixed)
    }
}

// MARK: - Qualified folder names (batch queue / summary disambiguation)

@Suite("Qualified folder names")
struct QualifiedFolderNameTests {

    @Test("A single folder shows just its own name")
    func singleFolder() {
        let a = URL(fileURLWithPath: "/Music/Band A/Parts")
        #expect(qualifiedFolderName(for: a, among: [a]) == "Parts")
    }

    @Test("Distinct sibling names need no qualification")
    func distinctSiblings() {
        let a = URL(fileURLWithPath: "/Music/Symphony 1")
        let b = URL(fileURLWithPath: "/Music/Symphony 2")
        #expect(qualifiedFolderName(for: a, among: [a, b]) == "Symphony 1")
    }

    @Test("Same-named folders under different parents are disambiguated")
    func sameNameDifferentParents() {
        let a = URL(fileURLWithPath: "/Music/Band A/Parts")
        let b = URL(fileURLWithPath: "/Music/Band B/Parts")
        #expect(qualifiedFolderName(for: a, among: [a, b]) == "Band A › Parts")
        #expect(qualifiedFolderName(for: b, among: [a, b]) == "Band B › Parts")
    }

    @Test("Siblings under a shared parent collapse to their own names")
    func siblingsUnderSharedParent() {
        let a = URL(fileURLWithPath: "/Music/Band/Parts")
        let b = URL(fileURLWithPath: "/Music/Band/Score")
        #expect(qualifiedFolderName(for: a, among: [a, b]) == "Parts")
    }
}

// MARK: - Batch job-folder expansion (Score Order Sorter)
// `expandToRenameJobFolders` walks dropped folders and returns every directory (any
// depth) that directly contains a renamable file.

@Suite("Batch job folder expansion")
struct JobFolderExpansionTests {

    var root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Ensures a directory exists at `path` (relative to root) and returns its URL.
    @discardableResult
    func dir(_ path: String) throws -> URL {
        let u = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Creates an (empty) file at `path` (relative to root), making parent dirs as needed.
    func file(_ path: String) throws {
        let u = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "x".write(to: u, atomically: true, encoding: .utf8)
    }

    @Test mutating func folderWithPDFsIsOneJob() throws {
        try file("Band/flute.pdf")
        try file("Band/oboe.pdf")
        let jobs = expandToRenameJobFolders([try dir("Band")])
        #expect(jobs.map { $0.lastPathComponent } == ["Band"])
    }

    @Test mutating func parentOfFoldersBatchesChildren() throws {
        try file("Parent/Band A/flute.pdf")
        try file("Parent/Band B/flute.pdf")
        let jobs = expandToRenameJobFolders([try dir("Parent")])
        #expect(jobs.map { $0.lastPathComponent } == ["Band A", "Band B"])
    }

    @Test mutating func discoversNestedFoldersAtAnyDepth() throws {
        try file("Top/A/parts/flute.pdf")
        try file("Top/B/inner/parts/flute.pdf")
        let jobs = expandToRenameJobFolders([try dir("Top")])
        #expect(jobs.count == 2)
        #expect(jobs.allSatisfy { $0.lastPathComponent == "parts" })
    }

    @Test mutating func imageScansCountAsJobs() throws {
        try file("Scans/flute.jpg")
        try file("Scans/oboe.png")
        let jobs = expandToRenameJobFolders([try dir("Scans")])
        #expect(jobs.map { $0.lastPathComponent } == ["Scans"])
    }

    @Test mutating func foldersWithNoRenamableFilesYieldNoJobs() throws {
        try file("Docs/readme.txt")
        let jobs = expandToRenameJobFolders([try dir("Docs")])
        #expect(jobs.isEmpty)
    }

    @Test mutating func parentAndPDFSubfolderAreBothJobs() throws {
        try file("Mix/score.pdf")          // direct PDFs → Mix is a job
        try file("Mix/sub/flute.pdf")      // PDF subfolder → Mix/sub is also a job
        let jobs = expandToRenameJobFolders([try dir("Mix")])
        #expect(jobs.count == 2)
        #expect(Set(jobs.map { $0.lastPathComponent }) == ["Mix", "sub"])
    }
}

// MARK: - Score-order numbering (shared by splitter Step 3 / bulk Step 2 / renamer)
// scoreOrderNumbers: score → 0, manual numbers reserved (others reflow), auto from 1.

@Suite("Score-order numbering")
struct ScoreOrderNumberingTests {

    func item(_ id: Int, score: Bool = false, manual: Int? = nil, skipped: Bool = false) -> PrefixItem {
        PrefixItem(id: id, proposedName: "n\(id).pdf", page: nil,
                   isScore: score, manualNumber: manual, isSkipped: skipped)
    }

    @Test func scoreGetsZeroInstrumentsStartAtOne() {
        let n = scoreOrderNumbers(forOrderedItems: [item(0, score: true), item(1), item(2)])
        #expect(n[0] == 0)
        #expect(n[1] == 1)
        #expect(n[2] == 2)
    }

    @Test func noScoreStillStartsAtOne() {   // the reported bug: Flute must not become 00
        let n = scoreOrderNumbers(forOrderedItems: [item(0), item(1)])
        #expect(n[0] == 1)
        #expect(n[1] == 2)
    }

    @Test("a number typed for the score or conductor beats its 00")
    func manualNumberOnTheScore() {
        let n = scoreOrderNumbers(forOrderedItems: [item(0, score: true, manual: 1), item(1), item(2)])
        #expect(n == [0: 1, 1: 2, 2: 3])
        #expect(scoreOrderNumbers(forOrderedItems: [item(0, score: true, manual: 0), item(1)]) == [0: 0, 1: 1])

        // The Score Order Sorter does the same.
        let folder = temporaryFolder("conductor")
        let files = ["Suite - Conductor.pdf", "Suite - Flute.pdf"].map { folder.appendingPathComponent($0) }
        let plan = planScoreOrderRename(files: files, order: InstrumentOrders.defaultOrders["band"]!, separator: " - ",
                                        manualOverrides: ["Suite - Conductor.pdf": 1])
        #expect(Set(plan.map(\.newName)) == ["01 - Suite - Conductor.pdf", "02 - Suite - Flute.pdf"])
    }

    @Test func manualNumberReservedWithReflow() {
        let n = scoreOrderNumbers(forOrderedItems: [item(0), item(1, manual: 1), item(2)])
        #expect(n[1] == 1)   // forced
        #expect(n[0] == 2)   // reflowed past the reserved 1
        #expect(n[2] == 3)
    }

    @Test func autoSkipsReservedManualNumber() {
        let n = scoreOrderNumbers(forOrderedItems: [item(0), item(1, manual: 1)])
        #expect(n[1] == 1)
        #expect(n[0] == 2)
    }

    @Test func skippedItemsOmittedAndDontConsumeNumbers() {
        let n = scoreOrderNumbers(forOrderedItems: [item(0), item(1, skipped: true), item(2)])
        #expect(n[1] == nil)
        #expect(n[0] == 1)
        #expect(n[2] == 2)   // gap closed — skip didn't consume a number
    }

    @Test func allManualKeepTheirNumbers() {
        let n = scoreOrderNumbers(forOrderedItems: [item(0, manual: 5), item(1, manual: 9)])
        #expect(n[0] == 5)
        #expect(n[1] == 9)
    }

    @Test func emptyYieldsEmpty() {
        #expect(scoreOrderNumbers(forOrderedItems: []).isEmpty)
    }
}
