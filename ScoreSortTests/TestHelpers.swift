//
//  TestHelpers.swift
//  ScoreSortTests
//
//  Helpers shared by every test file.
//  Split out of the original test file, Music_PDF_ManagerTests.swift, in #16.
//

import Testing
import Foundation
import PDFKit
@testable import ScoreSort

// MARK: - Shared test helpers

/// Writes a real PDF with `pages` blank pages to `url` using PDFKit.
/// Used wherever a test needs PDFDocument(url:) to succeed and return a non-zero page count.
func writePDF(pages: Int, to url: URL) {
    let doc = PDFDocument()
    for i in 0..<pages { doc.insert(PDFPage(), at: i) }
    doc.write(to: url)
}
