import Foundation
import SwiftUI
import Testing
@testable import UnBienApp

struct TallTextTests {
    private static let maxHeight = 1000.0
    private static let minWidth = 320.0

    private func pieces(_ s: String, _ cuts: TallText.Cuts, size: Double = 13, width: Double = 0.6) -> [String] {
        TallText.chunks(AttributedString(s), cuts: cuts, fontSize: size, charWidth: width)
            .map { String($0.characters) }
    }

    /// The pieces put back together give exactly `original`: each piece after
    /// the first follows its predecessor directly (a cut inside a line) or after
    /// one dropped line break (a cut at a break).
    private func rejoins(_ pieces: [String], _ original: String) -> Bool {
        var rest = Substring(original)
        for (i, piece) in pieces.enumerated() {
            if i > 0, !rest.hasPrefix(piece) || (piece.isEmpty && rest.first?.isNewline == true) {
                guard rest.first?.isNewline == true else { return false }
                rest = rest.dropFirst()
            }
            guard rest.hasPrefix(piece) else { return false }
            rest = rest.dropFirst(piece.count)
        }
        return rest.isEmpty
    }

    /// Every piece's estimated height (TallText's own counting) is within the
    /// cap, `factor` times over for prose, plus one line of slack.
    private func bounded(_ pieces: [String], size: Double = 13, width: Double = 0.6, factor: Double = 1) -> Bool {
        let lineHeight = size * RowHeightEstimator.lineBodyFactor
        let perLine = max(1, Int(Self.minWidth / (size * width)))
        return pieces.allSatisfy { piece in
            let lines = piece.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .reduce(0) { total, line in
                    let w = line.reduce(0) { $0 + (($1.unicodeScalars.first?.value ?? 0) >= 0x1100 ? 2 : 1) }
                    return total + max(1, (w + perLine - 1) / perLine)
                }
            return Double(lines) * lineHeight <= factor * Self.maxHeight + lineHeight
        }
    }

    @Test func shortAndEdgeTextStaysWhole() {
        for s in ["", "one\n\ntwo", "\n", "\n\n\n", "\nleading", "trailing\n"] {
            #expect(pieces(s, .lines) == [s])
            #expect(pieces(s, .paragraphs, size: 17, width: 0.5) == [s])
        }
    }

    @Test func paragraphsCutAtBlankLines() {
        let whole = (0..<60).map { "Paragraph \($0) " + String(repeating: "word ", count: 30) }
            .joined(separator: "\n\n")
        let p = pieces(whole, .paragraphs, size: 17, width: 0.5)
        #expect(p.count > 1)
        #expect(rejoins(p, whole))
        #expect(p.dropFirst().allSatisfy { $0.first == "\n" })
        #expect(bounded(p, size: 17, width: 0.5, factor: 2))
    }

    @Test func paragraphsWithoutBlankLinesAreStillBounded() {
        let whole = (0..<2000).map { "line \($0)" }.joined(separator: "\n")
        let p = pieces(whole, .paragraphs, size: 17, width: 0.5)
        #expect(p.count > 1)
        #expect(rejoins(p, whole))
        #expect(bounded(p, size: 17, width: 0.5, factor: 2))
    }

    @Test func linesCutAtAnyBreakAndAreBounded() {
        let whole = (0..<400).map { "let value\($0) = compute(\($0))" }.joined(separator: "\n")
        let p = pieces(whole, .lines)
        #expect(p.count > 1)
        #expect(rejoins(p, whole))
        #expect(bounded(p))
    }

    @Test func crlfCountsAsLineBreaks() {
        let whole = (0..<3000).map { "ok \($0)" }.joined(separator: "\r\n")
        let p = pieces(whole, .lines)
        #expect(p.count > 1)
        #expect(rejoins(p, whole))
        #expect(bounded(p))
    }

    @Test func shortLinesThenALongLineStayBounded() {
        let whole = Array(repeating: "x", count: 55).joined(separator: "\n") + "\n"
            + String(repeating: "a", count: 5_000)
        let p = pieces(whole, .lines)
        #expect(rejoins(p, whole))
        #expect(bounded(p))
    }

    @Test func aLineTooLongForOnePieceIsCutInside() {
        let whole = String(repeating: "{\"key\":\"value\"},", count: 2_000)
        let p = pieces(whole, .lines)
        #expect(p.count > 1)
        #expect(p.joined() == whole)
        #expect(bounded(p))
    }

    @Test func aLongLineIsCutAfterItsLastSpace() {
        let whole = String(repeating: "word ", count: 3_000)
        let p = pieces(whole, .paragraphs, size: 17, width: 0.5)
        #expect(p.count > 1)
        #expect(p.dropLast().allSatisfy { $0.last == " " })
        #expect(p.joined() == whole)
    }

    @Test func wideCharactersCountDouble() {
        let whole = String(repeating: "漢字かな", count: 1_500)
        let p = pieces(whole, .paragraphs, size: 17, width: 0.5)
        #expect(p.count > 1)
        #expect(p.joined() == whole)
        #expect(bounded(p, size: 17, width: 0.5, factor: 2))
        // As code, the same text is held to the plain cap.
        #expect(bounded(pieces(whole, .lines)))
    }

    @Test func aTrailingBreakIsKept() {
        let whole = (0..<300).map { "row \($0)" }.joined(separator: "\n") + "\n"
        let p = pieces(whole, .lines)
        #expect(p.count > 1)
        #expect(rejoins(p, whole))
        #expect(p.last?.last == "\n")
    }

    @Test func attributesSurviveACut() {
        var text = AttributedString((0..<300).map { "row \($0)" }.joined(separator: "\n"))
        text.foregroundColor = .red
        let p = TallText.chunks(text, cuts: .lines, fontSize: 13, charWidth: 0.6)
        #expect(p.count > 1)
        #expect(p.allSatisfy { piece in piece.runs.allSatisfy { $0.foregroundColor == .red } })
    }
}
