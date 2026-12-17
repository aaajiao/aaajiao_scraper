import Foundation

// Text logic behind the review column: word-level comparison, the website's
// layout of a work, image links and page-check notes. No views here, so the
// app tests can cover it.

// MARK: - Comparison

/// One run of text in a comparison: in both values, only in the published
/// value, or only in the proposed one.
struct TextChange: Equatable {
    enum Kind: Equatable {
        case same, removed, added
    }

    let kind: Kind
    let text: String
}

enum TextDiffGranularity: Equatable {
    /// Words, single Chinese characters, spaces and punctuation: running text.
    case words
    /// Whole lines: image lists and other one-value-per-line fields.
    case lines
}

extension RecordField {
    var diffGranularity: TextDiffGranularity {
        [.images, .highResImages, .videoLink].contains(self) ? .lines : .words
    }
}

/// Splits text into the units a reader notices when they change. A Latin word
/// or number is one unit. Each Chinese, Japanese or Korean character is its own
/// unit, since those scripts put no spaces between words.
func diffTokens(_ text: String, granularity: TextDiffGranularity) -> [String] {
    var tokens: [String] = []
    var current = ""
    switch granularity {
    case .lines:
        for character in text {
            current.append(character)
            if character.isNewline {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
    case .words:
        // 0: nothing open, 1: a word, 2: a run of spaces
        var open = 0
        for character in text {
            let kind: Int
            if isIdeographicCharacter(character) {
                kind = 3
            } else if character.isLetter || character.isNumber {
                kind = 1
            } else if character.isWhitespace {
                kind = 2
            } else {
                kind = 4
            }
            if kind == open && (kind == 1 || kind == 2) {
                current.append(character)
                continue
            }
            if !current.isEmpty { tokens.append(current) }
            current = String(character)
            open = kind
        }
        if !current.isEmpty { tokens.append(current) }
    }
    return tokens
}

private func isIdeographicCharacter(_ character: Character) -> Bool {
    character.unicodeScalars.contains { scalar in
        scalar.properties.isIdeographic
            || (0x3040...0x30FF).contains(scalar.value)  // Hiragana, Katakana
            || (0xAC00...0xD7AF).contains(scalar.value)  // Hangul syllables
    }
}

/// Above this many token pairs, a rewrite is shown as replaced whole instead of
/// being matched word by word. The review re-renders often; matching two long,
/// entirely different descriptions would hold up the window.
let maximumTextDiffCells = 1_500_000

/// What changed from `old` to `new`, in reading order. The common opening and
/// closing runs are matched first, so a small edit in a long description stays
/// cheap; the middle is matched as a longest common subsequence.
func textChanges(from old: String, to new: String, granularity: TextDiffGranularity = .words) -> [TextChange] {
    let a = diffTokens(old, granularity: granularity)
    let b = diffTokens(new, granularity: granularity)
    var prefix = 0
    while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] {
        prefix += 1
    }
    var suffix = 0
    while suffix < a.count - prefix && suffix < b.count - prefix
        && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
        suffix += 1
    }

    var changes: [TextChange] = []
    func append(_ kind: TextChange.Kind, _ text: String) {
        guard !text.isEmpty else { return }
        if let last = changes.last, last.kind == kind {
            changes[changes.count - 1] = TextChange(kind: kind, text: last.text + text)
        } else {
            changes.append(TextChange(kind: kind, text: text))
        }
    }

    append(.same, a[0..<prefix].joined())
    let middle = matchTokens(Array(a[prefix..<(a.count - suffix)]), Array(b[prefix..<(b.count - suffix)]))
    for change in middle {
        append(change.kind, change.text)
    }
    append(.same, a[(a.count - suffix)...].joined())
    return changes
}

private func matchTokens(_ a: [String], _ b: [String]) -> [TextChange] {
    let removedAll = a.map { TextChange(kind: .removed, text: $0) }
    let addedAll = b.map { TextChange(kind: .added, text: $0) }
    if a.isEmpty || b.isEmpty || a.count * b.count > maximumTextDiffCells {
        return removedAll + addedAll
    }
    // Compare small integers instead of strings in the inner loop.
    var ids: [String: Int] = [:]
    let left = a.map { token -> Int in
        if let id = ids[token] { return id }
        let id = ids.count
        ids[token] = id
        return id
    }
    let right = b.map { token -> Int in
        if let id = ids[token] { return id }
        let id = ids.count
        ids[token] = id
        return id
    }
    let n = left.count
    let m = right.count
    let width = m + 1
    // lengths[i * width + j]: the longest common run of left[i...] and right[j...]
    var lengths = [Int32](repeating: 0, count: (n + 1) * width)
    var i = n - 1
    while i >= 0 {
        var j = m - 1
        while j >= 0 {
            if left[i] == right[j] {
                lengths[i * width + j] = lengths[(i + 1) * width + j + 1] + 1
            } else {
                lengths[i * width + j] = max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
            }
            j -= 1
        }
        i -= 1
    }

    var result: [TextChange] = []
    i = 0
    var j = 0
    while i < n && j < m {
        if left[i] == right[j] {
            result.append(TextChange(kind: .same, text: a[i]))
            i += 1
            j += 1
        } else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] {
            result.append(TextChange(kind: .removed, text: a[i]))
            i += 1
        } else {
            result.append(TextChange(kind: .added, text: b[j]))
            j += 1
        }
    }
    while i < n {
        result.append(TextChange(kind: .removed, text: a[i]))
        i += 1
    }
    while j < m {
        result.append(TextChange(kind: .added, text: b[j]))
        j += 1
    }
    return result
}

// MARK: - The work as aaajiao.md shows it

/// One paragraph of a work on aaajiao.md: a label and its value.
struct SiteParagraph: Identifiable, Equatable {
    let id: Int
    let label: String
    let value: String
    let isLink: Bool
}

/// A work laid out as the website lays it out (`workToMarkdown` in the site's
/// shared/jsonToMarkdown.ts): the title, then Year, Type, Materials, Size,
/// Duration, Credits, Video and URL when set, the Chinese and English
/// descriptions, and the images.
struct SiteWorkLayout: Equatable {
    let title: String
    let paragraphs: [SiteParagraph]
    let images: [String]
}

extension ProposedRecord {
    var siteLayout: SiteWorkLayout {
        let title = value(for: .title)
        let titleCN = value(for: .titleCN)
        let showsChineseTitle = !titleCN.isEmpty
            && titleCN.trimmingCharacters(in: .whitespacesAndNewlines) != title.trimmingCharacters(in: .whitespacesAndNewlines)

        var paragraphs: [SiteParagraph] = []
        func add(_ label: String, _ value: String, isLink: Bool = false) {
            guard !value.isEmpty else { return }
            paragraphs.append(SiteParagraph(id: paragraphs.count, label: label, value: value, isLink: isLink))
        }
        add("Year", value(for: .year))
        add("Type", value(for: .type))
        add("Materials", value(for: .materials))
        add("Size", value(for: .size))
        add("Duration", value(for: .duration))
        add("Credits", value(for: .credits))
        add("Video", value(for: .videoLink), isLink: true)
        add("URL", url, isLink: true)
        add("中文描述", value(for: .descriptionCN))
        add("Description", value(for: .descriptionEN))

        let images = value(for: .images)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return SiteWorkLayout(
            title: showsChineseTitle ? "\(title) / \(titleCN)" : title,
            paragraphs: paragraphs,
            images: images
        )
    }
}

// MARK: - Images

/// Links in order, each once. The scraper writes the same list to `images` and
/// `high_res_images`, so most records hold every link twice.
func uniqueLinks(_ lists: [String]...) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for list in lists {
        for link in list where !link.isEmpty && seen.insert(link).inserted {
            result.append(link)
        }
    }
    return result
}

extension ProposedRecord {
    /// The images the review shows: `images`, or the full-resolution list when
    /// a record has only that.
    var reviewImageLinks: [String] {
        uniqueLinks(images.isEmpty ? high_res_images : images)
    }

    /// Every image link once, for the list of URLs.
    var allImageLinks: [String] {
        uniqueLinks(images, high_res_images)
    }

    /// True when the full-resolution list holds links that `images` does not.
    var hasSeparateHighResImages: Bool {
        !high_res_images.isEmpty && uniqueLinks(high_res_images) != uniqueLinks(images)
    }
}

// MARK: - Page check

extension PageCheckNote {
    var recordField: RecordField? { RecordField(rawValue: field) }

    var fieldLabel: String { recordField?.label ?? field }

    /// What the check did with the value, in one line.
    var summary: String {
        replacement.isEmpty
            ? "Not on the work's page, so it was left out:"
            : "Not on the work's page, so the page's own text replaced it:"
    }
}

extension ProposedRecord {
    func pageCheckNote(for field: RecordField) -> PageCheckNote? {
        page_check?.first { $0.field == field.rawValue }
    }
}

/// One sentence above a reviewed artwork when the page check took values out.
func pageCheckSummary(_ notes: [PageCheckNote]) -> String {
    let fields = notes.map(\.fieldLabel).joined(separator: ", ")
    let count = notes.count == 1 ? "1 value was" : "\(notes.count) values were"
    return "Page check: \(count) not on the work's page and left out (\(fields)). The removed text is shown with each field."
}
