import Foundation

func reviewTextTests() -> [AppTest] {
    [
        ("word tokens keep Latin words whole and split Chinese by character", {
            try expectEqual(
                diffTokens("Dimensions variable, 2016", granularity: .words),
                ["Dimensions", " ", "variable", ",", " ", "2016"],
                "Latin words, spaces and punctuation"
            )
            try expectEqual(diffTokens("视窗碑林 UV", granularity: .words), ["视", "窗", "碑", "林", " ", "UV"], "One token per Chinese character")
            try expectEqual(diffTokens("a\nb", granularity: .lines), ["a\n", "b"], "Line tokens keep their line break")
        }),
        ("text changes mark only the words that differ", {
            let changes = textChanges(from: "metal structure with UV print", to: "Metal structure, UV print")
            try expectEqual(
                changes.filter { $0.kind == .removed }.map(\.text).joined(separator: "|"),
                "metal| with",
                "Removed words"
            )
            try expectEqual(
                changes.filter { $0.kind == .added }.map(\.text).joined(separator: "|"),
                "Metal|,",
                "Added words"
            )
            try expectEqual(
                changes.filter { $0.kind != .added }.map(\.text).joined(),
                "metal structure with UV print",
                "The published side reads back as the old value"
            )
            try expectEqual(
                changes.filter { $0.kind != .removed }.map(\.text).joined(),
                "Metal structure, UV print",
                "The proposed side reads back as the new value"
            )
        }),
        ("text changes find a word lost inside a long description", {
            let old = "The work was first shown at the Liquid Left exhibition, adapted from a text by the artist."
            let new = "The work was first shown at the exhibition, adapted from a text by the artist."
            let changes = textChanges(from: old, to: new)
            try expectEqual(changes.filter { $0.kind == .added }.count, 0, "Nothing was added")
            try expectEqual(changes.filter { $0.kind == .removed }.map(\.text), ["Liquid Left "], "The lost words, as one run")
        }),
        ("text changes in Chinese mark single characters", {
            let changes = textChanges(from: "作品是与许聪共同完成。", to: "作品是与许聪和沈赳赳共同完成。")
            try expectEqual(changes.filter { $0.kind == .added }.map(\.text), ["和沈赳赳"], "Added characters")
            try expectEqual(changes.filter { $0.kind == .removed }.count, 0, "Nothing removed")
        }),
        ("text changes handle empty and identical values", {
            try expectEqual(textChanges(from: "", to: "New"), [TextChange(kind: .added, text: "New")], "A new value is all added")
            try expectEqual(textChanges(from: "Old", to: ""), [TextChange(kind: .removed, text: "Old")], "A cleared value is all removed")
            try expectEqual(textChanges(from: "Same", to: "Same"), [TextChange(kind: .same, text: "Same")], "No change")
            try expectEqual(textChanges(from: "", to: ""), [], "Nothing at all")
        }),
        ("image lists compare whole lines", {
            let changes = textChanges(
                from: "https://cdn.example.com/a_2000.jpg\nhttps://cdn.example.com/b_2000.jpg",
                to: "https://cdn.example.com/a_2000.jpg\nhttps://cdn.example.com/c_2000.jpg",
                granularity: RecordField.images.diffGranularity
            )
            try expectEqual(changes.filter { $0.kind == .removed }.map(\.text), ["https://cdn.example.com/b_2000.jpg"], "The removed link, whole")
            try expectEqual(changes.filter { $0.kind == .added }.map(\.text), ["https://cdn.example.com/c_2000.jpg"], "The added link, whole")
        }),
        ("very long rewrites are shown replaced whole", {
            let old = Array(repeating: "alpha", count: 1_300).joined(separator: " ")
            let new = Array(repeating: "beta", count: 1_300).joined(separator: " ")
            let changes = textChanges(from: old, to: new)
            try expectEqual(changes.map(\.kind), [.removed, .added], "One removed run and one added run")
            try expectEqual(changes.map(\.text), [old, new], "Both values intact")
        }),
        ("site layout follows the website's order and labels", {
            let record = reviewRecord(fields: [
                "title": "Windows Gravestone", "title_cn": "视窗碑林", "year": "2016", "type": "Installation",
                "materials": "Metal structure, UV print", "size": "", "duration": "", "credits": "With Xu Cong",
                "description_en": "English text", "description_cn": "中文", "video_link": "https://vimeo.com/1",
                "images": "https://cdn.example.com/1.jpg\n\nhttps://cdn.example.com/2.jpg",
            ])
            let layout = record.siteLayout
            try expectEqual(layout.title, "Windows Gravestone / 视窗碑林", "Title with its Chinese title")
            try expectEqual(
                layout.paragraphs.map(\.label),
                ["Year", "Type", "Materials", "Credits", "Video", "URL", "中文描述", "Description"],
                "Only set fields, in the site's order"
            )
            try expectEqual(layout.paragraphs.filter(\.isLink).map(\.label), ["Video", "URL"], "Links")
            try expectEqual(layout.images, ["https://cdn.example.com/1.jpg", "https://cdn.example.com/2.jpg"], "Images without blank lines")
        }),
        ("site layout leaves out a Chinese title equal to the title", {
            let record = reviewRecord(fields: ["title": "Meta", "title_cn": " Meta "])
            try expectEqual(record.siteLayout.title, "Meta", "No repeated title")
        }),
        ("unique links keep order and drop repeats", {
            try expectEqual(uniqueLinks(["a", "b", "a"], ["b", "c", ""]), ["a", "b", "c"], "Each link once")
            let same = reviewRecord(fields: [:], images: ["a", "b"], highRes: ["a", "b"])
            try expectEqual(same.allImageLinks, ["a", "b"], "Identical lists are listed once")
            try expect(!same.hasSeparateHighResImages, "Identical lists are not separate originals")
            let separate = reviewRecord(fields: [:], images: ["a"], highRes: ["a-large"])
            try expect(separate.hasSeparateHighResImages, "Different full-resolution links are shown as such")
            try expectEqual(reviewRecord(fields: [:], images: [], highRes: ["z"]).reviewImageLinks, ["z"], "Fall back to the full-resolution list")
        }),
        ("page-check notes decode and find their field", {
            let json = """
            {"id": 1, "batch_id": 2, "url": "https://eventstructure.com/Org-a", "slug": "Org-a", "status": "needs_review",
             "page_type": "artwork", "confidence": 0.9, "is_update": false, "title": "Org.a", "title_cn": "", "year": "2016",
             "type": "", "materials": "", "size": "", "duration": "", "credits": "", "description_en": "", "description_cn": "",
             "video_link": "", "images": [], "high_res_images": [], "error_message": null,
             "page_check": [{"field": "size", "value": "75 x 75 x 140 cm", "replacement": ""},
                            {"field": "materials", "value": "LED, acrylic, wood", "replacement": "PVC sheet"}]}
            """
            let record = try JSONDecoder().decode(ProposedRecord.self, from: Data(json.utf8))
            try expectEqual(record.pageCheckNote(for: .size)?.value, "75 x 75 x 140 cm", "Note for a cleared field")
            try expectEqual(record.pageCheckNote(for: .size)?.summary, "Not on the work's page, so it was left out:", "Cleared summary")
            try expectEqual(record.pageCheckNote(for: .materials)?.summary, "Not on the work's page, so the page's own text replaced it:", "Replaced summary")
            try expectNil(record.pageCheckNote(for: .year), "No note for an unchecked field")
            try expectEqual(
                pageCheckSummary(record.page_check ?? []),
                "Page check: 2 values were not on the work's page and left out (Dimensions, Materials). The removed text is shown with each field.",
                "Summary names the fields"
            )
        }),
        ("records without page-check notes still decode", {
            let json = """
            {"id": 1, "batch_id": 2, "url": "u", "slug": "s", "status": "accepted", "page_type": "artwork", "confidence": 1,
             "is_update": false, "title": "T", "title_cn": "", "year": "", "type": "", "materials": "", "size": "",
             "duration": "", "credits": "", "description_en": "", "description_cn": "", "video_link": "",
             "images": [], "high_res_images": [], "error_message": null}
            """
            let record = try JSONDecoder().decode(ProposedRecord.self, from: Data(json.utf8))
            try expectNil(record.page_check, "Older helpers send no notes")
            try expectNil(record.pageCheckNote(for: .size), "No note")
        }),
        ("contents group results by status in the run's order", {
            let records = [
                statusRecord(1, "accepted"), statusRecord(2, "needs_review"), statusRecord(3, "failed"),
                statusRecord(4, "ready_for_review"), statusRecord(5, "rejected"),
            ]
            let groups = reviewContents(records)
            try expectEqual(groups.map(\.title), ["to review", "accepted", "failed"], "Groups in review order")
            try expectEqual(groups.map { $0.records.map(\.id) }, [[2, 4], [1], [3]], "Run order inside a group; rejected left out")
            try expectEqual(reviewContents([statusRecord(1, "accepted")]).map(\.title), ["accepted"], "Empty groups left out")
            try expectEqual(ReviewFilter.allCases.map(\.word), ["all", "review", "accepted", "failed"], "Filter words")
            try expectEqual(reviewStatusWord("needs_review"), "to review", "Status word")
        }),
        ("an update lists and marks only what it changes", {
            let record = updateRecord(
                baseline: ["title": "Windows Gravestone", "title_cn": "视窗碑林", "year": "2016", "materials": "metal structure with UV print",
                           "size": "", "duration": "00:04:30", "images": "a\nb", "high_res_images": "a\nb"],
                fields: ["title": "Windows Gravestone", "title_cn": "视窗碑林", "year": "2016", "materials": "Metal structure, UV print",
                         "size": "Dimensions variable", "duration": "", "images": "a\nb\nc", "high_res_images": "a\nb\nc"]
            )
            try expectEqual(record.changedFields, [.materials, .size, .duration, .images], "Changed fields, the identical full-resolution list once")
            try expectEqual(record.reviewKind, "changed", "Kind")
            try expectEqual(record.contentsMark, "4", "Contents mark counts the changed fields")
            let paragraphs = record.reviewParagraphs
            try expectEqual(paragraphs.map(\.label), ["Year", "Materials", "Size", "Duration", "URL"], "Set, emptied and linked fields in the site's order")
            try expectEqual(paragraphs[0].changes, [TextChange(kind: .same, text: "2016")], "An unchanged field is one plain run")
            try expectEqual(paragraphs[1].proposedText, "Metal structure, UV print", "Proposed text without removed words")
            try expectEqual(paragraphs[3].changes, [TextChange(kind: .removed, text: "00:04:30")], "An emptied field shows what goes")
            try expect(paragraphs[4].isLink, "The work's URL is a link")
            try expectEqual(record.reviewTitleChanges, [TextChange(kind: .same, text: "Windows Gravestone / 视窗碑林")], "Unchanged title")
        }),
        ("a new work and an update without published values show plain text", {
            var fields = ["title": "gumdrop", "title_cn": "橡皮软糖", "year": "2017-2019"]
            let fresh = reviewRecord(fields: fields)
            try expectEqual(fresh.reviewKind, "new", "New work")
            try expectEqual(fresh.contentsMark, "new", "New mark")
            try expectEqual(fresh.reviewParagraphs.first?.changes, [TextChange(kind: .same, text: "2017-2019")], "No marks on a new work")
            fields["title"] = "gumdrop 2"
            let blind = updateRecord(baseline: ["title": "gumdrop"], fields: fields, baselineAvailable: false)
            try expectEqual(blind.reviewKind, "update", "Update without published values")
            try expectNil(blind.contentsMark, "No count without published values")
            try expectEqual(blind.reviewTitleChanges, [TextChange(kind: .same, text: "gumdrop 2 / 橡皮软糖")], "Title unmarked")
            let renamed = updateRecord(baseline: ["title": "gumdrop", "title_cn": "橡皮软糖"], fields: fields)
            try expectEqual(
                renamed.reviewTitleChanges,
                [TextChange(kind: .same, text: "gumdrop "), TextChange(kind: .added, text: "2 "), TextChange(kind: .same, text: "/ 橡皮软糖")],
                "Changed title words"
            )
        }),
        ("a field emptied by the page check keeps its note", {
            let note = PageCheckNote(field: "size", value: "75 x 75 x 140 cm", replacement: "")
            let record = reviewRecord(fields: ["title": "Org.a"], pageCheck: [note])
            let size = record.reviewParagraphs.first { $0.label == "Size" }
            try expectEqual(size?.changes, [], "Nothing to show but the note")
            try expectEqual(size?.note, note, "The note")
            try expectEqual(note.documentSummary, "page check · not on the work's page, left out", "Document line")
        }),
        ("published JSON follows the works file's order and escaping", {
            let record = reviewRecord(
                fields: ["title": "Say \"hi\"", "title_cn": "你好", "description_en": "a\nb", "images": "x.jpg\ny.jpg", "high_res_images": ""]
            )
            let expected = """
            {
              "url": "https://eventstructure.com/Windows-Gravestone",
              "title": "Say \\"hi\\"",
              "title_cn": "你好",
              "year": "",
              "type": "",
              "materials": "",
              "size": "",
              "duration": "",
              "credits": "",
              "description_en": "a\\nb",
              "description_cn": "",
              "images": [
                "x.jpg",
                "y.jpg"
              ],
              "high_res_images": [],
              "video_link": ""
            }
            """
            try expectEqual(record.publishedJSON, expected, "Printed like json.dumps(indent=2, ensure_ascii=False)")
            try expectEqual(record.publishedJSONTokens.filter { $0.kind == .key }.count, 14, "One key per field")
            try expectEqual(jsonQuoted("\u{1F}/"), "\"\\u001f/\"", "Control characters escaped, slashes kept")
        }),
    ]
}

private func reviewRecord(fields: [String: String], images: [String] = [], highRes: [String] = [], pageCheck: [PageCheckNote]? = nil) -> ProposedRecord {
    ProposedRecord(
        id: 1, batch_id: 1, url: "https://eventstructure.com/Windows-Gravestone", slug: "Windows-Gravestone",
        status: "needs_review", page_type: "artwork", confidence: 0.9, is_update: false,
        title: fields["title"] ?? "", title_cn: fields["title_cn"] ?? "", year: fields["year"] ?? "",
        type: fields["type"] ?? "", materials: fields["materials"] ?? "", size: fields["size"] ?? "",
        duration: fields["duration"] ?? "", credits: fields["credits"] ?? "",
        description_en: fields["description_en"] ?? "", description_cn: fields["description_cn"] ?? "",
        video_link: fields["video_link"] ?? "", images: images, high_res_images: highRes,
        error_message: nil, effective_fields: fields.isEmpty ? nil : fields, page_check: pageCheck
    )
}

private func updateRecord(baseline: [String: String], fields: [String: String], baselineAvailable: Bool = true) -> ProposedRecord {
    ProposedRecord(
        id: 2, batch_id: 1, url: "https://eventstructure.com/Windows-Gravestone", slug: "Windows-Gravestone",
        status: "needs_review", page_type: "artwork", confidence: 0.8, is_update: true,
        title: fields["title"] ?? "", title_cn: fields["title_cn"] ?? "", year: fields["year"] ?? "",
        type: "", materials: "", size: "", duration: "", credits: "", description_en: "", description_cn: "",
        video_link: "", images: [], high_res_images: [], error_message: nil,
        baseline_fields: baseline, effective_fields: fields, baseline_available: baselineAvailable
    )
}

private func statusRecord(_ id: Int, _ status: String) -> ProposedRecord {
    ProposedRecord(
        id: id, batch_id: 1, url: "https://eventstructure.com/w\(id)", slug: "w\(id)", status: status,
        page_type: "artwork", confidence: 1, is_update: false, title: "Work \(id)", title_cn: "", year: "",
        type: "", materials: "", size: "", duration: "", credits: "", description_en: "", description_cn: "",
        video_link: "", images: [], high_res_images: [], error_message: nil
    )
}
