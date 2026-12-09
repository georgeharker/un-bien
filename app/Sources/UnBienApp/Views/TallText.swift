import SwiftUI

/// Text of any length, drawn as a stack of `Text` pieces no taller than about
/// `maxHeight` points. One `Text` thousands of points tall is a single view
/// iOS can leave undrawn until much of it is on screen (its row's background
/// draws, its text doesn't); pieces stacked with no spacing show the same lines.
/// Modifiers on this view (font, foreground style, selection, frame) reach every
/// piece. Selection stops at a piece's edge, so `copyMenu` offers a context-menu
/// Copy of the whole text where the row has no menu of its own.
struct TallText: View {
    enum Cuts {
        /// Prose: at blank lines, or at a single line break once a piece reaches
        /// twice the cap without one, or inside a line too long for one piece.
        case paragraphs
        /// Code and tool output: at any line break, or inside a line too long
        /// for one piece.
        case lines
    }

    let text: AttributedString
    let cuts: Cuts
    /// The font size the text is drawn at, for the height bound.
    let fontSize: Double
    /// Character width as a fraction of the font size (wider for monospace).
    var charWidth: Double = 0.5
    /// Offer a context-menu Copy of the whole text when it's in several pieces.
    var copyMenu = false

    /// A monospaced character's width as a fraction of the font size.
    static let monoCharWidth = 0.6

    var body: some View {
        let pieces = Self.chunks(text, cuts: cuts, fontSize: fontSize, charWidth: charWidth)
        let stack = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                Text(piece)
            }
        }
        .accessibilityElement(children: .combine)
        if copyMenu, pieces.count > 1 {
            stack.contextMenu {
                Button {
                    copyToPasteboard(String(text.characters))
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
        } else {
            stack
        }
    }

    /// Splits `text` into pieces at most about `maxHeight` points tall (twice
    /// that for a `.paragraphs` piece with no blank line to cut at), bounded
    /// without layout so the split doesn't move with the width. Each hard line
    /// counts as ceil(width / chars-per-line) lines at the narrowest phone width
    /// (`minWidth`), at the estimator's line height; a character whose first
    /// scalar is U+1100 or above (CJK, emoji) counts double. A cut at a line
    /// break drops that break, so "A\nB" becomes "A" and "B", and "A\n\nB" cut
    /// at its blank line becomes "A" and "\nB": stacked, the pieces show the
    /// same lines. A cut never lands on the last character, so a trailing break
    /// stays. A line too long for the rest of a piece is cut inside it, after
    /// its last space where there is one.
    nonisolated static func chunks(_ text: AttributedString, cuts: Cuts, fontSize: Double,
                                   charWidth: Double = 0.5, maxHeight: Double = 1000,
                                   minWidth: Double = 320) -> [AttributedString] {
        let lineHeight = fontSize * RowHeightEstimator.lineBodyFactor
        let charsPerLine = max(1, Int(minWidth / (fontSize * charWidth)))
        let maxLines = max(1, Int(maxHeight / lineHeight))
        if fitsOnePiece(text, charsPerLine: charsPerLine, maxLines: maxLines) { return [text] }
        // Prose waits for a blank line up to twice the cap, then takes any break.
        let forceBreakAt = cuts == .lines ? maxLines : 2 * maxLines
        let chars = text.characters
        var pieces: [AttributedString] = []
        var start = chars.startIndex
        var lines = 0       // wrapped lines in the piece's completed hard lines
        var lineWidth = 0   // character width (wide = 2) on the current hard line
        var afterSpace: AttributedString.CharacterView.Index?  // just after its last space
        var cursor = chars.startIndex
        while cursor < chars.endIndex {
            let char = chars[cursor]
            let next = chars.index(after: cursor)
            if char.isNewline {
                lines += max(1, (lineWidth + charsPerLine - 1) / charsPerLine)
                lineWidth = 0
                afterSpace = nil
                let blankFollows = next < chars.endIndex && chars[next].isNewline
                let atBreak = cuts == .lines || blankFollows || lines >= forceBreakAt
                if lines >= maxLines, atBreak, cursor > start, next < chars.endIndex {
                    pieces.append(AttributedString(text[start..<cursor]))
                    start = next
                    lines = 0
                }
            } else {
                lineWidth += width(of: char)
                if char == " " { afterSpace = next }
                // The line can't fit in what's left of the piece (at least one
                // line): the cap for code, twice it for prose, which prefers to
                // wait for a blank line.
                if lineWidth >= max(1, forceBreakAt - lines) * charsPerLine, next < chars.endIndex {
                    let cut = afterSpace ?? next
                    pieces.append(AttributedString(text[start..<cut]))
                    start = cut
                    lines = 0
                    lineWidth = chars[cut..<next].reduce(0) { $0 + width(of: $1) }
                    afterSpace = nil
                }
            }
            cursor = next
        }
        if start < chars.endIndex || pieces.isEmpty {
            pieces.append(AttributedString(text[start..<chars.endIndex]))
        }
        return pieces
    }

    /// A character's width in narrow-character units: 2 for CJK and emoji.
    private nonisolated static func width(of char: Character) -> Int {
        (char.unicodeScalars.first?.value ?? 0) >= 0x1100 ? 2 : 1
    }

    /// Whether the text certainly fits in one piece, from a scalar count alone
    /// (cheaper than walking characters, and the common case): every scalar
    /// counted as wide, plus one line per line break.
    private nonisolated static func fitsOnePiece(_ text: AttributedString, charsPerLine: Int,
                                                 maxLines: Int) -> Bool {
        var scalars = 0
        var breaks = 0
        for scalar in text.unicodeScalars {
            scalars += 1
            if scalar == "\n" || scalar == "\r" { breaks += 1 }
            if breaks + 1 + (2 * scalars + charsPerLine - 1) / charsPerLine > maxLines { return false }
        }
        return true
    }
}

/// Put `string` on the system pasteboard.
@MainActor
func copyToPasteboard(_ string: String) {
    #if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(string, forType: .string)
    #else
    UIPasteboard.general.string = string
    #endif
}
