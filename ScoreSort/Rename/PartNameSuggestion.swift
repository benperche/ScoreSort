//
//  PartNameSuggestion.swift
//  ScoreSort
//
//  Bulk Part Rename's Suggest Names: read each file's part name off its first page and fill
//  in the names still blank. Every row shows its page beside the name, so they're checked
//  there rather than in a sheet. The reading is `Logic/PartRecognition.swift`.
//

import SwiftUI
import Combine
@preconcurrency import PDFKit

@MainActor
final class PartNameSuggestion: ObservableObject {
    enum State: Equatable {
        /// Offering to read the names.
        case offered
        case reading(done: Int, total: Int)
        /// Names filled in, by file, and how many were left blank because they weren't read.
        case filled([Int: String], unread: Int)
        /// Put away by the person.
        case dismissed
    }

    /// Reads pages: `PageTextCache`, except in tests.
    typealias PageReader = (_ pages: [PDFPage], _ cancel: CancelFlag,
                            _ progress: @escaping @MainActor (Int) -> Void) async -> [[RecognizedLine]?]

    @Published private(set) var state = State.offered
    private var cancelFlag = CancelFlag()
    private let readPages: PageReader

    init(readPages: @escaping PageReader = { await PageTextCache.shared.read($0, cancel: $1, progress: $2) }) {
        self.readPages = readPages
    }

    var isReading: Bool { if case .reading = state { true } else { false } }

    /// Reads the files at `indices` and returns a name for each one it could; nil if it was
    /// cancelled. A file whose first page doesn't give a name is looked at again on its second.
    func names(for indices: [Int], in documents: [PDFDocument], order: [String]) async -> [Int: String]? {
        guard !isReading, !indices.isEmpty else { return nil }
        let flag = CancelFlag()
        cancelFlag = flag
        state = .reading(done: 0, total: indices.count)

        // Every file's first page is read, named already or not: the title they share is how
        // it's told apart from a part name.
        var first = [[RecognizedLine]?](repeating: nil, count: documents.count)
        let readable = documents.indices.filter { documents[$0].pageCount > 0 }
        let lines = await readPages(readable.compactMap { documents[$0].page(at: 0) }, flag) { [weak self] n in
            guard let self, !flag.isSet, case .reading(let done, let total) = self.state else { return }
            self.state = .reading(done: max(done, min(n * total / max(readable.count, 1), total)), total: total)
        }
        guard !flag.isSet else { return nil }
        for (k, file) in readable.enumerated() where k < lines.count { first[file] = lines[k] }

        var second = [[RecognizedLine]?](repeating: nil, count: documents.count)
        let named = filePartNames(firstPages: first, secondPages: second, order: order)
        let again = indices.filter { named[$0] == nil && documents[$0].pageCount > 1 }
        if !again.isEmpty {
            let more = await readPages(again.compactMap { documents[$0].page(at: 1) }, flag) { _ in }
            guard !flag.isSet else { return nil }
            for (k, file) in again.enumerated() where k < more.count { second[file] = more[k] }
        }
        let all = filePartNames(firstPages: first, secondPages: second, order: order)
        var result: [Int: String] = [:]
        for file in indices { result[file] = all[file] }
        state = .filled(result, unread: indices.count - result.count)
        return result
    }

    /// Back to offering: new files, a cancelled reading, or names taken back out.
    func reset() {
        cancelFlag.set()
        state = .offered
    }

    func dismiss() { state = .dismissed }
}

/// The bar over Bulk Part Rename's list: the offer, the progress, then what was filled in.
struct SuggestNamesBar: View {
    @ObservedObject var suggestion: PartNameSuggestion
    /// False once every file has a name: there's nothing left to offer.
    let hasBlankNames: Bool
    let onSuggest: () -> Void
    let onUndo: ([Int: String]) -> Void

    var body: some View {
        switch suggestion.state {
        case .offered where hasBlankNames:
            SuggestionBar(text: "ScoreSort can read the part names off the pages and fill them in for you.") {
                Button("Suggest Names", action: onSuggest)
                    .buttonStyle(.borderedProminent)
                    .help("Read the part name at the top of each file and fill in the ones still blank. This happens on your Mac")
                BarDismissButton { suggestion.dismiss() }
            }
        case .reading(let done, let total):
            SuggestionBar(text: "Reading the part names\u{2026} \(done) of \(total)", progress: Double(done) / Double(max(total, 1))) {
                Button("Cancel") { suggestion.reset() }
            }
        case .filled(let names, let unread):
            SuggestionBar(text: Self.summary(filled: names.count, unread: unread)) {
                if !names.isEmpty { Button("Undo") { onUndo(names) } }
                BarDismissButton { suggestion.dismiss() }
            }
        default:
            EmptyView()
        }
    }

    static func summary(filled: Int, unread: Int) -> String {
        guard filled > 0 else { return "ScoreSort couldn\u{2019}t read any part names on these pages. Type them in below." }
        let start = "Filled in \(filled) name\(filled == 1 ? "" : "s"). They can be read wrong, so check each against its page."
        switch unread {
        case 0:  return start
        case 1:  return start + " One couldn\u{2019}t be read and is still blank."
        default: return start + " \(unread) couldn\u{2019}t be read and are still blank."
        }
    }
}
