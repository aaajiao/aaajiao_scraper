import Foundation

// Text logic behind the review document: word-level comparison, the website's
// layout of a work, the contents, the JSON a result publishes, image links and
// page-check notes. No views here, so the app tests can cover it.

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
/// A work's title as the site writes it: "Title / 中文标题", or the title alone
/// when the Chinese title is empty or the same.
func siteTitleLine(title: String, titleCN: String) -> String {
    let showsChineseTitle = !titleCN.isEmpty
        && titleCN.trimmingCharacters(in: .whitespacesAndNewlines) != title.trimmingCharacters(in: .whitespacesAndNewlines)
    return showsChineseTitle ? "\(title) / \(titleCN)" : title
}

struct SiteWorkLayout: Equatable {
    let title: String
    let paragraphs: [SiteParagraph]
    let images: [String]
}

extension ProposedRecord {
    var siteLayout: SiteWorkLayout {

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
            title: siteTitleLine(title: value(for: .title), titleCN: value(for: .titleCN)),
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

    /// The note's line in the review document.
    var documentSummary: String {
        replacement.isEmpty
            ? "page check · not on the work's page, left out"
            : "page check · not on the work's page, replaced by the page's own text"
    }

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

// MARK: - The review document

/// The three readings of a run, named like the website's views (`.md`,
/// `curl`, `bin`, `skill`): the same results as the site will show them, as
/// their changes, and as the data they publish.
enum ReviewDocumentMode: String, CaseIterable, Identifiable {
    case md = ".md"
    case diff
    case json

    var id: String { rawValue }
    var title: String { rawValue }

    var help: String {
        switch self {
        case .md: return "Each work as aaajiao.md will show it, with the changed words marked"
        case .diff: return "Only the changed fields: the published value and the proposed one"
        case .json: return "The fields each result writes to aaajiao_works.json"
        }
    }
}

extension RecordField {
    /// The field's label in the review document: the website's label where
    /// the site shows the field.
    var documentLabel: String {
        switch self {
        case .title: return "Title"
        case .titleCN: return "中文标题"
        case .year: return "Year"
        case .type: return "Type"
        case .materials: return "Materials"
        case .size: return "Size"
        case .duration: return "Duration"
        case .credits: return "Credits"
        case .descriptionEN: return "Description"
        case .descriptionCN: return "中文描述"
        case .videoLink: return "Video"
        case .images: return "图片"
        case .highResImages: return "图片 · full resolution"
        }
    }
}

extension ReviewFilter {
    /// The filter as the document's contents line writes it.
    var word: String {
        switch self {
        case .all: return "all"
        case .pending: return "review"
        case .accepted: return "accepted"
        case .failed: return "failed"
        }
    }
}

/// A result's status in the document's words.
func reviewStatusWord(_ status: String) -> String {
    switch status {
    case "ready_for_review", "needs_review": return "to review"
    case "accepted": return "accepted"
    case "failed": return "failed"
    default: return status.replacingOccurrences(of: "_", with: " ")
    }
}

/// One group of the document's contents: the results with one status.
struct ReviewContentsGroup: Identifiable, Equatable {
    let filter: ReviewFilter
    let records: [ProposedRecord]

    var id: String { filter.rawValue }
    var title: String { filter == .pending ? "to review" : filter.word }
}

/// The contents of a run: results to review, then accepted, then failed.
/// Empty groups are left out; each group keeps the run's order.
func reviewContents(_ records: [ProposedRecord]) -> [ReviewContentsGroup] {
    [ReviewFilter.pending, .accepted, .failed].compactMap { filter in
        let matching = records.filter { filter.matches($0) }
        return matching.isEmpty ? nil : ReviewContentsGroup(filter: filter, records: matching)
    }
}

/// One paragraph of a work in the review document: the site's label, the
/// value with the words this result changes, and any page-check note.
struct ReviewParagraph: Identifiable, Equatable {
    let label: String
    let field: RecordField?
    let changes: [TextChange]
    let isLink: Bool
    let note: PageCheckNote?

    var id: String { label }

    /// The value the site will show, without removed words.
    var proposedText: String {
        changes.filter { $0.kind != .removed }.map(\.text).joined()
    }
}

extension ProposedRecord {
    /// True when the published values are at hand to compare against.
    var showsChanges: Bool {
        is_update && baseline_available == true
    }

    /// The fields this result changes: for an update, the fields that differ
    /// from the published work; for a new work, the fields it sets. The
    /// full-resolution list is left out when it is the same list as the images.
    var changedFields: [RecordField] {
        RecordField.allCases.filter { field in
            if field == .highResImages && value(for: .highResImages) == value(for: .images) { return false }
            return value(for: field) != (baselineValue(for: field) ?? "")
        }
    }

    /// "new", "changed" or "no change": what publishing this result does.
    var reviewKind: String {
        guard is_update else { return "new" }
        guard showsChanges else { return "update" }
        return changedFields.isEmpty ? "no change" : "changed"
    }

    /// The mark beside a work in the contents, like a year's count on the
    /// site: how many fields an update changes, or "new".
    var contentsMark: String? {
        guard status != "failed" else { return nil }
        guard is_update else { return "new" }
        return showsChanges ? "\(changedFields.count)" : nil
    }

    /// A field's value with the words this result removes and adds, or the
    /// value alone when there is nothing to compare.
    func inlineChanges(for field: RecordField) -> [TextChange] {
        let new = value(for: field)
        let old = showsChanges ? (baselineValue(for: field) ?? "") : new
        guard old != new else { return new.isEmpty ? [] : [TextChange(kind: .same, text: new)] }
        return textChanges(from: old, to: new, granularity: field.diffGranularity)
    }

    /// The title line, "Title / 中文标题", with its changed words.
    var reviewTitleChanges: [TextChange] {
        let new = siteTitleLine(title: value(for: .title), titleCN: value(for: .titleCN))
        guard showsChanges, let oldTitle = baselineValue(for: .title) else {
            return [TextChange(kind: .same, text: new)]
        }
        let old = siteTitleLine(title: oldTitle, titleCN: baselineValue(for: .titleCN) ?? "")
        return old == new ? [TextChange(kind: .same, text: new)] : textChanges(from: old, to: new)
    }

    /// The work's paragraphs in the website's order and with its labels. A
    /// field is listed when the site will show it, when this result empties
    /// it, or when the page check took its value out.
    var reviewParagraphs: [ReviewParagraph] {
        var paragraphs: [ReviewParagraph] = []
        func add(_ label: String, _ field: RecordField, isLink: Bool = false) {
            let changes = inlineChanges(for: field)
            let note = pageCheckNote(for: field)
            guard !changes.isEmpty || note != nil else { return }
            paragraphs.append(ReviewParagraph(label: label, field: field, changes: changes, isLink: isLink, note: note))
        }
        add("Year", .year)
        add("Type", .type)
        add("Materials", .materials)
        add("Size", .size)
        add("Duration", .duration)
        add("Credits", .credits)
        add("Video", .videoLink, isLink: true)
        if !url.isEmpty {
            paragraphs.append(ReviewParagraph(label: "URL", field: nil, changes: [TextChange(kind: .same, text: url)], isLink: true, note: nil))
        }
        add("中文描述", .descriptionCN)
        add("Description", .descriptionEN)
        return paragraphs
    }

    /// The image links in the edited values, one per line, without blanks.
    func links(in field: RecordField) -> [String] {
        value(for: field)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - The data a result publishes

/// A piece of printed JSON, kept apart so the view can colour it as the
/// website's curl tab does.
struct JSONToken: Equatable {
    enum Kind: Equatable {
        case key, string, punctuation
    }

    let kind: Kind
    let text: String
}

/// A string as Python's `json.dumps(..., ensure_ascii=False)` writes it, the
/// way the scraper writes `aaajiao_works.json`.
func jsonQuoted(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        case "\u{08}": out += "\\b"
        case "\u{0C}": out += "\\f"
        default:
            if scalar.value < 0x20 {
                out += String(format: "\\u%04x", scalar.value)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    return out + "\""
}

extension ProposedRecord {
    /// The fields this result writes to `aaajiao_works.json`, in the file's
    /// order and printed with its two-space indent.
    var publishedJSONTokens: [JSONToken] {
        enum Value {
            case text(String)
            case list([String])
        }
        let entries: [(String, Value)] = [
            ("url", .text(url)),
            ("title", .text(value(for: .title))),
            ("title_cn", .text(value(for: .titleCN))),
            ("year", .text(value(for: .year))),
            ("type", .text(value(for: .type))),
            ("materials", .text(value(for: .materials))),
            ("size", .text(value(for: .size))),
            ("duration", .text(value(for: .duration))),
            ("credits", .text(value(for: .credits))),
            ("description_en", .text(value(for: .descriptionEN))),
            ("description_cn", .text(value(for: .descriptionCN))),
            ("images", .list(links(in: .images))),
            ("high_res_images", .list(links(in: .highResImages))),
            ("video_link", .text(value(for: .videoLink))),
        ]
        var tokens = [JSONToken(kind: .punctuation, text: "{\n")]
        for (index, entry) in entries.enumerated() {
            let comma = index == entries.count - 1 ? "" : ","
            tokens.append(JSONToken(kind: .punctuation, text: "  "))
            tokens.append(JSONToken(kind: .key, text: jsonQuoted(entry.0)))
            tokens.append(JSONToken(kind: .punctuation, text: ": "))
            switch entry.1 {
            case .text(let text):
                tokens.append(JSONToken(kind: .string, text: jsonQuoted(text)))
                tokens.append(JSONToken(kind: .punctuation, text: comma + "\n"))
            case .list(let items) where items.isEmpty:
                tokens.append(JSONToken(kind: .punctuation, text: "[]" + comma + "\n"))
            case .list(let items):
                tokens.append(JSONToken(kind: .punctuation, text: "[\n"))
                for (itemIndex, item) in items.enumerated() {
                    tokens.append(JSONToken(kind: .punctuation, text: "    "))
                    tokens.append(JSONToken(kind: .string, text: jsonQuoted(item)))
                    tokens.append(JSONToken(kind: .punctuation, text: (itemIndex == items.count - 1 ? "" : ",") + "\n"))
                }
                tokens.append(JSONToken(kind: .punctuation, text: "  ]" + comma + "\n"))
            }
        }
        tokens.append(JSONToken(kind: .punctuation, text: "}"))
        return tokens
    }

    var publishedJSON: String {
        publishedJSONTokens.map(\.text).joined()
    }
}
