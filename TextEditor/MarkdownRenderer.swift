//
//  MarkdownRenderer.swift
//  Text Editor
//
//  Created by Charlie Lockyer on 1/17/26.
//

import AppKit
import SwiftUI

/// Converts Markdown text to NSAttributedString for display in NSTextView.
///
/// Design decisions:
/// - Uses NSAttributedString (not WKWebView) to avoid sandbox permission issues
/// - Uses system colors (NSColor.labelColor, etc.) for automatic dark mode support
/// - Optimized for performance via batched text processing (see CLAUDE.md "Performance Optimization")
struct MarkdownRenderer {

    /// Pre-computed paragraph style to avoid creating new instances for every text chunk.
    private static let defaultParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        return style
    }()

    static func render(_ markdown: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let lines = markdown.components(separatedBy: "\n")

        var inCodeBlock = false
        var codeBlockContent: [String] = []
        var inList = false

        for (index, line) in lines.enumerated() {
            // Handle code blocks
            if line.hasPrefix("```") {
                if inCodeBlock {
                    let code = codeBlockContent.joined(separator: "\n")
                    result.append(renderCodeBlock(code))
                    result.append(NSAttributedString(string: "\n"))
                    codeBlockContent = []
                    inCodeBlock = false
                } else {
                    inCodeBlock = true
                }
                continue
            }

            if inCodeBlock {
                codeBlockContent.append(line)
                continue
            }

            // Handle headings
            if line.hasPrefix("######") {
                result.append(renderHeading(String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces), level: 6))
            } else if line.hasPrefix("#####") {
                result.append(renderHeading(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces), level: 5))
            } else if line.hasPrefix("####") {
                result.append(renderHeading(String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces), level: 4))
            } else if line.hasPrefix("###") {
                result.append(renderHeading(String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), level: 3))
            } else if line.hasPrefix("##") {
                result.append(renderHeading(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces), level: 2))
            } else if line.hasPrefix("#") {
                result.append(renderHeading(String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces), level: 1))
            }
            // Handle horizontal rules
            else if isHorizontalRule(line) {
                result.append(renderHorizontalRule())
            }
            // Handle blockquotes
            else if line.hasPrefix(">") {
                let content = String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                result.append(renderBlockquote(content))
            }
            // Handle unordered lists
            else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                let content = String(line.dropFirst(2))
                result.append(renderListItem(content, ordered: false, number: 0))
                inList = true
            }
            // Handle ordered lists
            else if let (number, content) = parseOrderedListItem(line) {
                result.append(renderListItem(content, ordered: true, number: number))
                inList = true
            }
            // Handle empty lines
            else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                result.append(NSAttributedString(string: "\n"))
                inList = false
            }
            // Handle regular paragraphs
            else {
                result.append(renderParagraph(line))
            }

            // Add newline between elements
            if index < lines.count - 1 && !inCodeBlock {
                let nextLine = lines[index + 1]
                let isNextListItem = nextLine.hasPrefix("- ") || nextLine.hasPrefix("* ") || nextLine.hasPrefix("+ ") || parseOrderedListItem(nextLine) != nil
                if !(inList && isNextListItem) {
                    result.append(NSAttributedString(string: "\n"))
                }
            }
        }

        return result
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3 else { return false }
        let first = trimmed.first!
        guard first == "-" || first == "*" || first == "_" else { return false }
        return trimmed.allSatisfy { $0 == first }
    }

    private static func parseOrderedListItem(_ line: String) -> (Int, String)? {
        var idx = line.startIndex
        while idx < line.endIndex && line[idx].isNumber {
            idx = line.index(after: idx)
        }
        guard idx > line.startIndex,
              idx < line.endIndex,
              line[idx] == ".",
              line.index(after: idx) < line.endIndex,
              line[line.index(after: idx)] == " " else {
            return nil
        }
        let number = Int(line[line.startIndex..<idx]) ?? 1
        let content = String(line[line.index(idx, offsetBy: 2)...])
        return (number, content)
    }

    private static func renderHeading(_ text: String, level: Int) -> NSAttributedString {
        let sizes: [Int: CGFloat] = [1: 28, 2: 24, 3: 20, 4: 17, 5: 15, 6: 13]
        let size = sizes[level] ?? 17

        let font = NSFont.systemFont(ofSize: size, weight: .semibold)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.paragraphSpacingBefore = level <= 2 ? 24 : 16
        paragraphStyle.paragraphSpacing = 8

        let result = NSMutableAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle
        ])

        if level <= 2 {
            result.append(NSAttributedString(string: "\n"))
            result.append(NSAttributedString(string: "─────────────────────────────────────────────────────\n", attributes: [
                .font: NSFont.systemFont(ofSize: 2),
                .foregroundColor: NSColor.separatorColor
            ]))
        }

        return result
    }

    private static func renderParagraph(_ text: String) -> NSAttributedString {
        return renderInlineFormatting(text, baseFont: NSFont.systemFont(ofSize: 14))
    }

    /// Renders inline formatting (bold, italic, code, links, strikethrough) within a line of text.
    ///
    /// PERFORMANCE CRITICAL: This method was the source of severe performance issues.
    /// Original O(n^2) implementation processed character-by-character, creating a new
    /// String and NSAttributedString for EACH character.
    ///
    /// Current implementation uses "fast path batching": scan ahead for runs of regular
    /// text and emit them as a single chunk. Only process special characters individually.
    /// See CLAUDE.md "Performance Optimization" for details.
    private static func renderInlineFormatting(_ text: String, baseFont: NSFont) -> NSAttributedString {
        let result = NSMutableAttributedString()

        // Characters that could start markdown formatting - anything else can be batched
        let specialChars: Set<Character> = ["`", "*", "_", "~", "["]

        var index = text.startIndex

        while index < text.endIndex {
            let char = text[index]

            // FAST PATH: Batch regular text until we hit a special character.
            // This is the key optimization - instead of creating an NSAttributedString
            // for each character, we scan ahead and emit entire chunks at once.
            if !specialChars.contains(char) {
                let startIndex = index
                while index < text.endIndex && !specialChars.contains(text[index]) {
                    index = text.index(after: index)
                }
                let chunk = String(text[startIndex..<index])
                result.append(NSAttributedString(string: chunk, attributes: [
                    .font: baseFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: defaultParagraphStyle
                ]))
                continue
            }

            // Try to match inline code: `code`
            if char == "`", let match = matchInlineCode(text, from: index) {
                result.append(NSAttributedString(string: match.content, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: baseFont.pointSize * 0.9, weight: .regular),
                    .foregroundColor: NSColor.labelColor,
                    .backgroundColor: NSColor.quaternaryLabelColor
                ]))
                index = match.end
                continue
            }

            // Try to match bold+italic: ***text*** or ___text___
            if (char == "*" || char == "_"), let match = matchBoldItalic(text, from: index) {
                let font = NSFont.systemFont(ofSize: baseFont.pointSize, weight: .bold).withTraits(.italic)
                result.append(NSAttributedString(string: match.content, attributes: [
                    .font: font,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: defaultParagraphStyle
                ]))
                index = match.end
                continue
            }

            // Try to match bold: **text** or __text__
            if (char == "*" || char == "_"), let match = matchBold(text, from: index) {
                result.append(NSAttributedString(string: match.content, attributes: [
                    .font: NSFont.systemFont(ofSize: baseFont.pointSize, weight: .bold),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: defaultParagraphStyle
                ]))
                index = match.end
                continue
            }

            // Try to match italic: *text* or _text_
            if (char == "*" || char == "_"), let match = matchItalic(text, from: index) {
                let font = NSFont.systemFont(ofSize: baseFont.pointSize, weight: .regular).withTraits(.italic)
                result.append(NSAttributedString(string: match.content, attributes: [
                    .font: font,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: defaultParagraphStyle
                ]))
                index = match.end
                continue
            }

            // Try to match strikethrough: ~~text~~
            if char == "~", let match = matchStrikethrough(text, from: index) {
                result.append(NSAttributedString(string: match.content, attributes: [
                    .font: baseFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .paragraphStyle: defaultParagraphStyle
                ]))
                index = match.end
                continue
            }

            // Try to match link: [text](url)
            if char == "[", let match = matchLink(text, from: index) {
                result.append(NSAttributedString(string: match.text, attributes: [
                    .font: baseFont,
                    .foregroundColor: NSColor.linkColor,
                    .link: match.url,
                    .paragraphStyle: defaultParagraphStyle
                ]))
                index = match.end
                continue
            }

            // No match - emit single character and continue
            result.append(NSAttributedString(string: String(char), attributes: [
                .font: baseFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: defaultParagraphStyle
            ]))
            index = text.index(after: index)
        }

        return result
    }

    // MARK: - Inline Matching Functions
    //
    // These functions attempt to match markdown syntax starting at a given index.
    // They return nil if no match is found, allowing the caller to try other patterns
    // or emit the character as literal text.
    //
    // All matching uses String.Index directly (not integer offsets) for O(1) character access.
    // String creation is deferred until a match is confirmed, avoiding allocations on failed matches.

    private struct InlineMatch {
        let content: String      // The text inside the delimiters (e.g., "bold" from **bold**)
        let end: String.Index    // Index immediately after the closing delimiter
    }

    private struct LinkMatch {
        let text: String         // Link display text
        let url: String          // Link URL
        let end: String.Index    // Index immediately after the closing )
    }

    private static func matchInlineCode(_ text: String, from start: String.Index) -> InlineMatch? {
        guard text[start] == "`" else { return nil }
        let afterBacktick = text.index(after: start)
        guard afterBacktick < text.endIndex else { return nil }

        var idx = afterBacktick
        while idx < text.endIndex {
            if text[idx] == "`" {
                let content = String(text[afterBacktick..<idx])
                return InlineMatch(content: content, end: text.index(after: idx))
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func matchBoldItalic(_ text: String, from start: String.Index) -> InlineMatch? {
        let delim = text[start]
        guard delim == "*" || delim == "_" else { return nil }

        // Need at least 3 delimiters
        var idx = start
        var count = 0
        while idx < text.endIndex && text[idx] == delim && count < 3 {
            idx = text.index(after: idx)
            count += 1
        }
        guard count == 3 else { return nil }

        let contentStart = idx
        // Find closing ***
        while idx < text.endIndex {
            if text[idx] == delim {
                var closeCount = 0
                var closeIdx = idx
                while closeIdx < text.endIndex && text[closeIdx] == delim && closeCount < 3 {
                    closeIdx = text.index(after: closeIdx)
                    closeCount += 1
                }
                if closeCount == 3 {
                    let content = String(text[contentStart..<idx])
                    if !content.isEmpty {
                        return InlineMatch(content: content, end: closeIdx)
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func matchBold(_ text: String, from start: String.Index) -> InlineMatch? {
        let delim = text[start]
        guard delim == "*" || delim == "_" else { return nil }

        // Need exactly 2 delimiters
        let second = text.index(after: start)
        guard second < text.endIndex && text[second] == delim else { return nil }

        let third = text.index(after: second)
        // Make sure it's not actually *** (bold+italic)
        if third < text.endIndex && text[third] == delim { return nil }

        let contentStart = third
        guard contentStart < text.endIndex else { return nil }

        var idx = contentStart
        while idx < text.endIndex {
            if text[idx] == delim {
                let next = text.index(after: idx)
                if next < text.endIndex && text[next] == delim {
                    let afterClose = text.index(after: next)
                    // Make sure it's not ***
                    if afterClose >= text.endIndex || text[afterClose] != delim {
                        let content = String(text[contentStart..<idx])
                        if !content.isEmpty {
                            return InlineMatch(content: content, end: afterClose)
                        }
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func matchItalic(_ text: String, from start: String.Index) -> InlineMatch? {
        let delim = text[start]
        guard delim == "*" || delim == "_" else { return nil }

        let second = text.index(after: start)
        // Make sure it's not ** (bold)
        if second < text.endIndex && text[second] == delim { return nil }

        let contentStart = second
        guard contentStart < text.endIndex else { return nil }

        var idx = contentStart
        while idx < text.endIndex {
            if text[idx] == delim {
                let next = text.index(after: idx)
                // Make sure closing is single delimiter
                if next >= text.endIndex || text[next] != delim {
                    let content = String(text[contentStart..<idx])
                    if !content.isEmpty {
                        return InlineMatch(content: content, end: next)
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func matchStrikethrough(_ text: String, from start: String.Index) -> InlineMatch? {
        guard text[start] == "~" else { return nil }

        let second = text.index(after: start)
        guard second < text.endIndex && text[second] == "~" else { return nil }

        let contentStart = text.index(after: second)
        guard contentStart < text.endIndex else { return nil }

        var idx = contentStart
        while idx < text.endIndex {
            if text[idx] == "~" {
                let next = text.index(after: idx)
                if next < text.endIndex && text[next] == "~" {
                    let content = String(text[contentStart..<idx])
                    if !content.isEmpty {
                        return InlineMatch(content: content, end: text.index(after: next))
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func matchLink(_ text: String, from start: String.Index) -> LinkMatch? {
        guard text[start] == "[" else { return nil }

        var idx = text.index(after: start)

        // Find closing ]
        while idx < text.endIndex && text[idx] != "]" {
            idx = text.index(after: idx)
        }
        guard idx < text.endIndex else { return nil }

        let linkText = String(text[text.index(after: start)..<idx])

        // Expect (
        idx = text.index(after: idx)
        guard idx < text.endIndex && text[idx] == "(" else { return nil }

        let urlStart = text.index(after: idx)
        idx = urlStart

        // Find closing )
        while idx < text.endIndex && text[idx] != ")" {
            idx = text.index(after: idx)
        }
        guard idx < text.endIndex else { return nil }

        let url = String(text[urlStart..<idx])
        return LinkMatch(text: linkText, url: url, end: text.index(after: idx))
    }

    private static func renderCodeBlock(_ code: String) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.headIndent = 12
        paragraphStyle.firstLineHeadIndent = 12
        paragraphStyle.tailIndent = -12
        paragraphStyle.paragraphSpacingBefore = 8
        paragraphStyle.paragraphSpacing = 8

        return NSAttributedString(string: code, attributes: [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .backgroundColor: NSColor.textBackgroundColor.blended(withFraction: 0.05, of: NSColor.labelColor) ?? NSColor.textBackgroundColor,
            .paragraphStyle: paragraphStyle
        ])
    }

    private static func renderBlockquote(_ text: String) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 14)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.headIndent = 20
        paragraphStyle.firstLineHeadIndent = 20
        paragraphStyle.paragraphSpacingBefore = 8
        paragraphStyle.paragraphSpacing = 8

        let result = NSMutableAttributedString(string: "│ ", attributes: [
            .font: font,
            .foregroundColor: NSColor.tertiaryLabelColor
        ])

        result.append(NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraphStyle
        ]))

        return result
    }

    private static func renderListItem(_ text: String, ordered: Bool, number: Int) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 14)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.headIndent = 24
        paragraphStyle.firstLineHeadIndent = 8

        let bullet = ordered ? "\(number). " : "•  "

        let result = NSMutableAttributedString(string: bullet, attributes: [
            .font: font,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraphStyle
        ])

        result.append(renderInlineFormatting(text, baseFont: font))

        return result
    }

    private static func renderHorizontalRule() -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.paragraphSpacingBefore = 16
        paragraphStyle.paragraphSpacing = 16

        return NSAttributedString(string: "────────────────────────────────────────────────────────────\n", attributes: [
            .font: NSFont.systemFont(ofSize: 8),
            .foregroundColor: NSColor.separatorColor,
            .paragraphStyle: paragraphStyle
        ])
    }
}

// MARK: - NSFont Extension

extension NSFont {
    /// Adds symbolic traits (like .italic) to an existing font.
    /// Returns self if the trait cannot be applied (fallback for missing font variants).
    func withTraits(_ traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let descriptor = fontDescriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
    }
}
