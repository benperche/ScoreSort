//
//  PDFManager.swift
//  ScoreSort
//
//  `PDFManager`: the loaded document shared by Split (inside `SplitModel`) and Rotate.
//  Moved out of the main file (ScoreSortApp.swift) in #16; one module, so nothing imports it.
//

import SwiftUI
@preconcurrency import PDFKit
import UniformTypeIdentifiers
import Combine

// MARK: - PDF Manager
class PDFManager: ObservableObject {
    @Published var pdfDocument: PDFDocument?
    @Published var currentFileName: String?
    /// The file the user loaded. Retained so output dialogs can default to its folder
    /// (it survives in-place document rebuilds like A3 split / booklet reorder, which
    /// replace `pdfDocument` and would otherwise drop `PDFDocument.documentURL`).
    @Published var sourceURL: URL?

    func loadPDF(from url: URL) {
        guard let document = PDFDocument(url: url) else {
            print("Failed to load PDF")
            return
        }

        self.pdfDocument = document
        self.currentFileName = url.deletingPathExtension().lastPathComponent
        self.sourceURL = url
    }

    func clearPDF() {
        pdfDocument = nil
        currentFileName = nil
        sourceURL = nil
    }
    
    func saveRotatedPDF(to url: URL, baseRotation: RotationAngle, additionalRotationMode: RotationMode, additionalRotationAngle: RotationAngle, pageRotationOverrides: [Int: Int] = [:], completion: PDFAlertHandler) {
        guard let document = pdfDocument else { return }

        let newDocument = PDFDocument()

        for pageIndex in 0..<document.pageCount {
            guard let originalPage = document.page(at: pageIndex),
                  let page = originalPage.copy() as? PDFPage else { continue }

            let pageNumber = pageIndex + 1

            if baseRotation.degrees != 0 {
                page.rotation += baseRotation.degrees
            }

            // Per-page individual rotation (applied on top of the base rotation)
            let individualDegrees = pageRotationOverrides[pageIndex, default: 0]
            if individualDegrees != 0 {
                page.rotation += individualDegrees
            }

            let shouldApplyAdditional: Bool
            switch additionalRotationMode {
            case .odd:
                shouldApplyAdditional = pageNumber % 2 == 1
            case .even:
                shouldApplyAdditional = pageNumber % 2 == 0
            case .none:
                shouldApplyAdditional = false
            }

            if shouldApplyAdditional {
                page.rotation += additionalRotationAngle.degrees
            }

            newDocument.insert(page, at: pageIndex)
        }

        // `write(to:)` only answers true or false; this keeps the reason.
        if let problem = savePDFDocument(newDocument, to: url) {
            completion("Couldn’t Save the PDF", problem, true)
        } else {
            completion("PDF Saved Successfully", "Your rotated PDF has been saved to:\n\(url.path)", false)
        }
    }
    
    /// The files a split will write, named as Steps 2 and 3 show them. Shared by the Split tab's
    /// background save and `saveSplitPDF`; the writing is `writeSplitFiles` (Logic/SplitLogic.swift),
    /// shared with the command line, so all of them produce identical files.
    func splitPlans(baseFileName: String, customFileNames: [Int: String], pageToFileMapping: [Int: Int],
                    skippedPages: Set<Int> = [], separator: String = "_", partFolders: [Int: String] = [:]) -> [SplitFilePlan] {
        guard let document = pdfDocument else { return [] }
        let onlyFile = splitActiveFileCount(pageToFile: pageToFileMapping, skippedPages: skippedPages) == 1
        return splitFilePlans(pageToFile: pageToFileMapping, pageCount: document.pageCount,
                              skippedPages: skippedPages) { fileIndex in
            // "Sort into folders": a file's section/instrument folder, by file index.
            partFolderPath(splitOutputFileName(base: baseFileName, separator: separator,
                                               suffix: customFileNames[fileIndex] ?? "", fileIndex: fileIndex,
                                               onlyFile: onlyFile),
                           folder: partFolders[fileIndex])
        }
    }

    /// What to tell the user about a finished split save (not a cancelled one).
    static func splitSaveMessage(_ report: SplitWriteReport, folder: URL) -> (title: String, message: String, isError: Bool) {
        if report.failures.isEmpty {
            return ("PDF Split Successfully", "Created \(report.written.count) file(s) in:\n\(folder.path)", false)
        }
        let reasons = report.failures.map { "\($0.name): \($0.reason)" }.joined(separator: "\n")
        return (report.written.isEmpty ? "Save Failed" : "Partial Success",
                "Created \(report.written.count) file(s), but \(report.failures.count) failed:\n\(reasons)",
                true)
    }

    /// Writes the split on the calling thread. The Split tab saves in the background instead
    /// (`SplitView.writeInBackground`); this stays for callers that want the result at once.
    func saveSplitPDF(to folderURL: URL, baseFileName: String, customFileNames: [Int: String], pageToFileMapping: [Int: Int], skippedPages: Set<Int> = [], separator: String = "_", stampJob: StampJob? = nil, partFolders: [Int: String] = [:], completion: PDFAlertHandler) {
        guard let document = pdfDocument else { return }
        let plans = splitPlans(baseFileName: baseFileName, customFileNames: customFileNames,
                               pageToFileMapping: pageToFileMapping, skippedPages: skippedPages,
                               separator: separator, partFolders: partFolders)
        let report = writeSplitFiles(plans, from: document, to: folderURL, stampJob: stampJob)
        let outcome = Self.splitSaveMessage(report, folder: folderURL)
        completion(outcome.title, outcome.message, outcome.isError)
    }
}
