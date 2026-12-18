import AppKit
import SwiftUI

private let focusReviewSearchNotification = Notification.Name("AaajiaoImporter.FocusReviewSearch")

/// The importer window as one document, in aaajiao.md's terms: the wordmark
/// and three views of the same results (`.md`, `diff`, `json`), as the site has
/// `.md`, `curl`, `bin` and `skill`; a contents line set like the site's year
/// index; then every result of the run, one after another, each with its own
/// actions. No sidebar, toolbar or icons: everything is text on the paper tone.
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var mode: ReviewDocumentMode

    init(mode: ReviewDocumentMode = .md) {
        _mode = State(initialValue: mode)
    }

    var body: some View {
        VStack(spacing: 0) {
            DocumentHeader(mode: $mode)
            if model.isShowingImportSheet {
                ImportLine()
            } else if model.shouldShowStatusBanner {
                StatusLine()
            }
            RunDocument(mode: mode)
        }
        .frame(minWidth: 900, maxWidth: .infinity, minHeight: 620, maxHeight: .infinity)
        .background(SiteStyle.paper.ignoresSafeArea())
        .foregroundStyle(SiteStyle.primary)
        .tint(SiteStyle.accent)
        .sheet(isPresented: $model.isShowingRecordEditor) { RecordEditorSheet().environmentObject(model) }
        .sheet(isPresented: $model.isShowingApplyConfirmation) { ApplyReviewSheet().environmentObject(model) }
        .alert("Reset the local workspace?", isPresented: $model.isShowingResetConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Workspace", role: .destructive) { model.confirmWorkspaceReset() }
        } message: {
            Text("This removes all local review results and reloads published artwork data. Artworks already on GitHub are kept.")
        }
        .confirmationDialog("Discard the current review run?", isPresented: $model.isShowingDiscardConfirmation, titleVisibility: .visible) {
            Button("Discard Run", role: .destructive) { model.confirmDiscardCurrentRun() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the current run's unpublished review results.") }
        .confirmationDialog("Remove this artwork from review?", isPresented: $model.isShowingDeleteConfirmation, titleVisibility: .visible) {
            Button("Remove from Queue", role: .destructive) { model.confirmDeleteSelectedRecord() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the result from the review queue. Published artwork data is unchanged.") }
        .onAppear { model.bootstrapIfNeeded() }
    }
}

// MARK: - Header

/// The site's header: the wordmark with the view tabs on its baseline, a line
/// beneath naming the archive, and a rule. The three actions sit at the right
/// like the site's small bordered buttons.
private struct DocumentHeader: View {
    @EnvironmentObject private var model: AppModel
    @Binding var mode: ReviewDocumentMode

    var body: some View {
        HStack(alignment: .bottom, spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 19) {
                    Text("aaajiao")
                        .font(SiteStyle.mono(32, medium: true))
                        .tracking(-0.64)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 2) {
                        ForEach(ReviewDocumentMode.allCases) { item in
                            SiteTab(
                                title: item.title,
                                isActive: hasResults && mode == item,
                                help: hasResults ? item.help : Self.noResultsHelp
                            ) { mode = item }
                        }
                    }
                    // The tabs change how each result of the run is shown. A run
                    // without results has nothing for them to change, so they
                    // stay faint, none of them chosen, until a check or an
                    // import brings works in; each says why on hover. (An outer
                    // `.help` on this row would replace the tabs' own, even "".)
                    .disabled(!hasResults)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Views")
                }
                Text(subtitle)
                    .font(SiteStyle.mono(12.5))
                    .tracking(0.5)
                    .foregroundStyle(SiteStyle.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 16)
            HStack(spacing: 8) {
                Button("check site") { model.startSync() }
                    .buttonStyle(SiteButtonStyle())
                    .disabled(!model.canStartImport)
                    .help("Find new and changed works on eventstructure.com (⇧⌘I)")
                Button("import url") { model.requestImportSheet() }
                    .buttonStyle(SiteButtonStyle())
                    .disabled(!model.canOpenImportSheet)
                    .help("Import one work page (⌘N)")
                Button(publishTitle) { model.requestApply() }
                    .buttonStyle(SiteButtonStyle(kind: .primary))
                    .disabled(!model.canRequestGitHubSync)
                    .help(publishHelp)
                    .accessibilityLabel(publishHelp)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 18)
        .overlay(alignment: .bottom) { SiteRule() }
        .siteColumn()
    }

    static let noResultsHelp = "This run has no works to review. The views show each result once a check or an import finds works."

    private var hasResults: Bool { !model.visibleCurrentRecords.isEmpty }

    private var subtitle: String {
        var parts = ["导入审阅 / Importer"]
        if let batch = model.currentBatchSummary {
            parts.append("run \(batch.id)")
            parts.append(batch.mode == "manual" ? "url import" : "site check")
        }
        return parts.joined(separator: " · ")
    }

    private var acceptedCount: Int { model.currentBatchDetail?.accepted_count ?? 0 }

    private var publishTitle: String {
        acceptedCount > 0 ? "publish \(acceptedCount) →" : "publish"
    }

    private var publishHelp: String {
        acceptedCount > 0
            ? "Publish \(acceptedCount) accepted work\(acceptedCount == 1 ? "" : "s") to GitHub (⇧⌘P)"
            : "Accept a work to publish it to GitHub (⇧⌘P)"
    }
}

// MARK: - Status and import lines

/// One line under the header for what the importer is doing or has to say:
/// the site's loading text, a thin blue rule for progress, the page being read.
private struct StatusLine: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDimmed = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                if let busy = model.busyStatusMessage {
                    HStack(alignment: .firstTextBaseline) {
                        Text(busy)
                            .opacity(isDimmed && progress == nil ? 0.35 : 1)
                        Spacer(minLength: 12)
                        if let progress {
                            Text("\(progress.completed) / \(progress.total)").foregroundStyle(SiteStyle.tertiary)
                        }
                    }
                    if let progress {
                        ProgressRule(fraction: Double(progress.completed) / Double(max(progress.total, 1)))
                    }
                    if !model.syncCurrentURL.isEmpty {
                        Text(model.syncCurrentURL)
                            .font(SiteStyle.mono(11.5))
                            .foregroundStyle(SiteStyle.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if model.canCancelCurrentImport {
                        Text("Stopping keeps the results so far.")
                            .font(SiteStyle.text(12.5))
                            .foregroundStyle(SiteStyle.secondary)
                    }
                } else {
                    Text(message)
                        .foregroundStyle(messageColor)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(SiteStyle.mono(12.5))
            .frame(maxWidth: .infinity, alignment: .leading)

            if model.canCancelCurrentImport {
                Button("stop") { model.cancelCurrentImport() }
                    .buttonStyle(SiteButtonStyle())
            } else if model.isCancellingImport {
                Text("stopping…").font(SiteStyle.mono(12.5)).foregroundStyle(SiteStyle.tertiary)
            }
            if needsSettings {
                Button("settings") { presentSettingsWindow(openWindow) }
                    .buttonStyle(SiteButtonStyle())
            }
        }
        .padding(.horizontal, isError ? 12 : 0)
        .padding(.vertical, 11)
        .background(isError ? SiteStyle.code : Color.clear)
        .overlay(alignment: .bottom) { SiteRule() }
        .siteColumn()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { isDimmed = true }
        }
    }

    private var progress: SyncProgress? {
        guard let progress = model.syncProgress, progress.total > 0 else { return nil }
        return progress
    }

    private var needsSettings: Bool {
        !model.hasSavedOpenAIKey || !model.openAIAccessErrorMessage.isEmpty
    }

    private var isError: Bool {
        model.busyStatusMessage == nil && (!model.openAIAccessErrorMessage.isEmpty || model.statusTone == .error)
    }

    private var message: String {
        if !model.openAIAccessErrorMessage.isEmpty { return model.openAIAccessErrorMessage }
        if model.hasKeychainAccessFailure { return "The OpenAI key could not be read. Unlock Keychain and try again." }
        if !model.hasSavedOpenAIKey { return "Add your OpenAI key in settings to import and check works." }
        return model.statusMessage
    }

    private var messageColor: Color {
        if isError { return SiteStyle.primary }
        switch model.statusTone {
        case .success: return SiteStyle.accent
        case .warning: return SiteStyle.primary
        default: return SiteStyle.secondary
        }
    }
}

/// Progress as a one-point rule that fills with the site's blue.
private struct ProgressRule: View {
    let fraction: Double

    var body: some View {
        GeometryReader { bounds in
            ZStack(alignment: .leading) {
                SiteStyle.rule
                SiteStyle.accent.frame(width: bounds.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 1)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

/// Importing one page, as a command line under the header, in the curl tab's
/// code tone: `$ import https://eventstructure.com/…`.
private struct ImportLine: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Text("$ import").foregroundStyle(SiteStyle.tertiary)
                    TextField("", text: $model.manualURL)
                        .textFieldStyle(.plain)
                        .foregroundStyle(SiteStyle.primary)
                        .overlay(alignment: .leading) {
                            if model.manualURL.isEmpty {
                                Text(verbatim: "https://eventstructure.com/…")
                                    .foregroundStyle(SiteStyle.tertiary)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .focused($isFieldFocused)
                        .disabled(model.isImportingURL)
                        .onSubmit { if model.canSubmitManualURL { model.submitURL() } }
                        .onExitCommand { cancel() }
                        .accessibilityLabel("Work page URL")
                }
                .font(SiteStyle.mono(12.5))
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(SiteStyle.code)
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(SiteStyle.rule, lineWidth: 1))

                Button(model.isImportingURL ? "stop" : "cancel") { cancel() }
                    .buttonStyle(SiteButtonStyle(kind: .quiet))
                    .disabled(model.isImportingURL && !model.canCancelCurrentImport)
                    .keyboardShortcut(.cancelAction)
                Button("import ↩") { model.submitURL() }
                    .buttonStyle(SiteButtonStyle(kind: .primary))
                    .disabled(!model.canSubmitManualURL)
            }
            Group {
                if let message = model.manualURLValidationMessage {
                    Text(message).foregroundStyle(SiteStyle.primary)
                } else if !model.canRunProtectedActions {
                    HStack(spacing: 10) {
                        Text("Add an OpenAI key in settings to import.")
                        Button("settings") {
                            model.cancelImportSheet()
                            presentSettingsWindow(openWindow)
                        }
                        .buttonStyle(SiteTextButtonStyle(emphasis: true))
                    }
                } else if model.isImportingURL {
                    Text(model.isCancellingImport ? "Stopping the import…" : "Importing the page and checking it against the work's own text…")
                } else if model.statusTone == .error {
                    Text(model.statusMessage).foregroundStyle(SiteStyle.primary).textSelection(.enabled)
                } else {
                    Text("One eventstructure.com work page. The result waits here for review.")
                }
            }
            .font(SiteStyle.text(13))
            .foregroundStyle(SiteStyle.secondary)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { SiteRule() }
        .siteColumn()
        .onAppear { isFieldFocused = true }
    }

    private func cancel() {
        if model.isImportingURL { model.cancelCurrentImport() } else { model.cancelImportSheet() }
    }
}

// MARK: - The document

/// The run as one document: the contents, then every result in the run's
/// order. A result is selected by clicking it or its title in the contents;
/// the keyboard commands (accept, edit, remove) act on the selection. When
/// the selection moves on its own, after an accept or a "next" command, the
/// document scrolls to it.
private struct RunDocument: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mode: ReviewDocumentMode
    @FocusState private var isSearchFocused: Bool
    @State private var clickedID: Int?
    @State private var previousSelection: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.visibleCurrentRecords.isEmpty {
                        EmptyRun()
                    } else {
                        RunOverview(searchFocus: $isSearchFocused) { record in
                            choose(record)
                            scroll(to: record.id, with: proxy)
                        }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(model.filteredCurrentRecords) { record in
                                RecordEntry(
                                    record: record,
                                    mode: mode,
                                    isSelected: model.selectedRecordID == record.id,
                                    select: { choose(record) }
                                )
                                .padding(.top, 38)
                                .id(record.id)
                            }
                        }
                        if model.filteredCurrentRecords.isEmpty {
                            NoMatches().padding(.top, 34)
                        }
                    }
                }
                .padding(.top, 20)
                .padding(.bottom, 56)
                .siteColumn()
            }
            .onChange(of: model.selectedRecordID) { id in
                defer {
                    previousSelection = id
                    clickedID = nil
                }
                // The first selection after loading leaves the contents in view.
                guard let id, previousSelection != nil, id != clickedID else { return }
                scroll(to: id, with: proxy)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: focusReviewSearchNotification)) { _ in
            isSearchFocused = true
        }
    }

    private func choose(_ record: ProposedRecord) {
        guard model.selectedRecordID != record.id else { return }
        clickedID = record.id
        model.selectRecord(record)
    }

    private func scroll(to id: Int, with proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo(id, anchor: .top)
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .top) }
        }
    }
}

/// The contents line and the contents: the status filters with their counts
/// raised beside them, the search, the published data this run compares with,
/// and every title of the run grouped by status, like the site's year index.
private struct RunOverview: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var searchFocus: FocusState<Bool>.Binding
    let open: (ProposedRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 18) {
                HStack(spacing: 2) {
                    ForEach(ReviewFilter.allCases) { filter in
                        SiteTab(
                            title: filter.word,
                            count: count(filter),
                            isActive: model.reviewFilter == filter,
                            help: "Show \(filter.title.lowercased())"
                        ) { model.reviewFilter = filter }
                    }
                }
                .fixedSize()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Show")
                Spacer(minLength: 12)
                TextField("", text: $model.searchText)
                    .siteField(placeholder: "search", isEmpty: model.searchText.isEmpty)
                    .focused(searchFocus)
                    .frame(minWidth: 120, maxWidth: 190)
                    .accessibilityLabel("Search titles and URLs")
            }

            let groups = reviewContents(model.filteredCurrentRecords)
            if !groups.isEmpty || model.availableBatches.count > 1 {
                VStack(alignment: .leading, spacing: 9) {
                    if model.availableBatches.count > 1 {
                        RunsLine()
                    }
                    ForEach(groups) { group in
                        HStack(alignment: .top, spacing: 0) {
                            (Text(group.title) + siteSuperscript("\(group.records.count)"))
                                .font(SiteStyle.mono(12.8))
                                .foregroundStyle(SiteStyle.tertiary)
                                .frame(width: 116, alignment: .leading)
                            FlowLayout(spacing: 24, lineSpacing: 8) {
                                ForEach(group.records) { record in
                                    ContentsEntry(record: record, isSelected: model.selectedRecordID == record.id) { open(record) }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            WorkspaceLine()
            if model.hasBaselineWarning {
                Text(baselineDetail(model.settings))
                    .font(SiteStyle.text(12.5))
                    .foregroundStyle(SiteStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func count(_ filter: ReviewFilter) -> Int {
        model.visibleCurrentRecords.filter { filter.matches($0) }.count
    }
}

/// A title in the contents, with the mark the site gives a year: the number
/// of fields an update changes, or "new".
private struct ContentsEntry: View {
    let record: ProposedRecord
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            (Text(record.displayTitle).underline(isSelected || isHovered, color: color) + siteSuperscript(record.contentsMark))
                .font(SiteStyle.mono(12.8))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(record.url)
        .accessibilityLabel("\(record.displayTitle), \(reviewStatusWord(record.status))")
    }

    private var color: Color {
        if record.status == "accepted" { return SiteStyle.accent }
        if record.reviewKind == "no change" { return SiteStyle.tertiary }
        return SiteStyle.primary
    }
}

/// The workspace's recent runs, newest first, set like the site's year index:
/// each run's number with its number of results raised beside it. The run on
/// screen is underlined, as the selected title is; a click opens another.
private struct RunsLine: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            (Text("runs") + siteSuperscript(nil))
                .font(SiteStyle.mono(12.8))
                .foregroundStyle(SiteStyle.tertiary)
                .frame(width: 116, alignment: .leading)
            FlowLayout(spacing: 24, lineSpacing: 8) {
                ForEach(model.availableBatches) { batch in
                    RunLink(batch: batch, isCurrent: batch.id == model.currentBatchID) {
                        model.selectBatch(id: batch.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(model.isBusy || model.isShowingRecordEditor)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Runs")
    }
}

private struct RunLink: View {
    let batch: BatchSummary
    let isCurrent: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            (Text("\(batch.id)").underline(isHovered || isCurrent, color: SiteStyle.primary) + siteSuperscript("\(batch.total_records)"))
                .font(SiteStyle.mono(12.8))
                .foregroundStyle(SiteStyle.primary)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var help: String {
        let kind = batch.mode == "manual" ? "url import" : "site check"
        return "run \(batch.id) · \(kind) · \(batch.total_records) result\(batch.total_records == 1 ? "" : "s")"
    }
}

/// The published data this run compares with, the OpenAI key's state and
/// the way to settings, as one quiet line.
private struct WorkspaceLine: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 6) {
            if let url = model.baselineCommitURL {
                Button("\(String((model.settings.baseline_commit ?? "").prefix(7))) ↗") { NSWorkspace.shared.open(url) }
                    .buttonStyle(SiteTextButtonStyle(size: 12))
                    .help("The published data this run compares with")
            } else {
                Text(baselineLabel(model.settings.baseline_status))
            }
            Text("·")
            Text(apiWord)
                .foregroundStyle(model.hasAuthenticationError || !model.openAIAccessErrorMessage.isEmpty ? SiteStyle.primary : SiteStyle.tertiary)
                .help(apiHelp)
            Text("·")
            Button("settings") { presentSettingsWindow(openWindow) }
                .buttonStyle(SiteTextButtonStyle(size: 12))
                .help("Settings (⌘,)")
            if model.canDiscardCurrentRun {
                Text("·")
                Button("discard run…") { model.requestDiscardCurrentRun() }
                    .buttonStyle(SiteTextButtonStyle(size: 12))
                    .help("Remove this run's unpublished results")
            }
        }
        .font(SiteStyle.mono(12))
        .foregroundStyle(SiteStyle.tertiary)
        .lineLimit(1)
        .fixedSize()
    }

    private var apiWord: String {
        if model.hasAuthenticationError { return "api key rejected" }
        if !model.openAIAccessErrorMessage.isEmpty { return "api needs attention" }
        if model.hasVerifiedOpenAIKey { return "api checked" }
        return model.hasSavedOpenAIKey ? "api key saved" : "api key needed"
    }

    private var apiHelp: String {
        if model.hasAuthenticationError { return "OpenAI rejected the key. Update it in settings." }
        if model.hasVerifiedOpenAIKey { return "OpenAI account access checked. Model access is checked during import." }
        return model.hasSavedOpenAIKey ? "OpenAI key saved; access has not been checked." : "An OpenAI key is needed to import."
    }
}

private struct NoMatches: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            Text("no works match").foregroundStyle(SiteStyle.tertiary)
            Button("show all") {
                model.searchText = ""
                model.reviewFilter = .all
            }
            .buttonStyle(SiteTextButtonStyle(emphasis: true, size: 13))
        }
        .font(SiteStyle.mono(13))
    }
}

/// What the window says when the run holds nothing: what to do next, as text
/// and two of the site's buttons, and the three steps the first time.
private struct EmptyRun: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    private var isImporting: Bool { model.isImportingURL || model.isSyncingSite }
    private var hasNoUpdates: Bool { model.hasCompletedEmptySiteCheck && !model.isBusy }
    private var publicationNeedsAttention: Bool {
        guard let publication = model.lastPublication else { return false }
        return publication.needsLocalCleanup || publication.remainingCount == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(SiteStyle.mono(19, medium: true))
                .tracking(-0.2)
            Text(description)
                .font(SiteStyle.text(14))
                .lineSpacing(4)
                .foregroundStyle(SiteStyle.secondary)
                .frame(maxWidth: 560, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !model.isBusy {
                HStack(spacing: 8) {
                    if let url = model.lastPublication?.commitURL, !hasNoUpdates {
                        Button("view commit ↗") { NSWorkspace.shared.open(url) }
                            .buttonStyle(SiteButtonStyle())
                    }
                    if publicationNeedsAttention {
                        Button("reload") { model.refreshFromUI() }
                            .buttonStyle(SiteButtonStyle(kind: .primary))
                    } else if !model.canRunProtectedActions || model.hasAuthenticationError {
                        Button(model.hasAuthenticationError ? "settings" : "add an api key") { presentSettingsWindow(openWindow) }
                            .buttonStyle(SiteButtonStyle(kind: .primary))
                    } else {
                        Button("check site") { model.startSync() }
                            .buttonStyle(SiteButtonStyle(kind: .primary))
                            .disabled(!model.canStartImport)
                        Button("import url") { model.requestImportSheet() }
                            .buttonStyle(SiteButtonStyle())
                            .disabled(!model.canOpenImportSheet)
                    }
                }
                .padding(.top, 4)
            }
            if model.lastPublication == nil && !hasNoUpdates && !isImporting {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 8) {
                    step("1", "import", "Check the site for new and changed works, or import one page.")
                    step("2", "review", "Read each work as the site will show it; edit, then accept.")
                    step("3", "publish", "Send the accepted works to GitHub; aaajiao.md follows.")
                }
                .padding(.top, 22)
            }
            if model.availableBatches.count > 1 {
                RunsLine().padding(.top, 22)
            }
            HStack {
                WorkspaceLine()
            }
            .padding(.top, model.availableBatches.count > 1 ? 12 : 26)
        }
        .padding(.top, 18)
    }

    private func step(_ number: String, _ word: String, _ detail: String) -> some View {
        GridRow {
            Text(number).font(SiteStyle.mono(12.5)).foregroundStyle(SiteStyle.tertiary)
            Text(word).font(SiteStyle.mono(12.5))
            Text(detail).font(SiteStyle.text(13.5)).foregroundStyle(SiteStyle.secondary)
        }
    }

    private var title: String {
        if isImporting { return "Reading the site…" }
        if hasNoUpdates { return "Nothing changed on the site" }
        if let publication = model.lastPublication { return publication.title }
        return "Bring the archive up to date"
    }

    private var description: String {
        if isImporting { return "Each work appears here when the import finishes." }
        if hasNoUpdates { return "No new or changed work needs review. You can still import a single page." }
        if let publication = model.lastPublication { return "\(publication.changesDescription). \(publication.nextStep)" }
        return "Import from eventstructure.com, review here, then publish to GitHub."
    }
}

// MARK: - One result

/// One result of the run, set as the site sets a work: a quiet line saying
/// what it is with its actions at the right, the title over a rule, then the
/// reading the header's view asks for. The selected result has a blue rule in
/// the margin.
private struct RecordEntry: View {
    let record: ProposedRecord
    let mode: ReviewDocumentMode
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(metaLine)
                    .font(SiteStyle.mono(12))
                    .tracking(0.3)
                    .foregroundStyle(SiteStyle.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 12)
                EntryActions(record: record, isSelected: isSelected, select: select)
            }
            .padding(.bottom, 10)
            Text(markedText(record.reviewTitleChanges, color: SiteStyle.primary))
                .font(SiteStyle.mono(17.6, medium: true))
                .tracking(-0.18)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
            SiteRule().padding(.bottom, 12)
            if let message = record.error_message, !message.isEmpty {
                EntryNote(record: record, message: message).padding(.bottom, 14)
            }
            switch mode {
            case .md: EntryReading(record: record)
            case .diff: EntryChanges(record: record)
            case .json: EntryJSON(record: record)
            }
            if let history = record.error_history, !history.isEmpty {
                EntryHistory(history: history).padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { select() })
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(isSelected ? SiteStyle.accent : Color.clear)
                .frame(width: 2)
                .offset(x: -20)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(record.displayTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var metaLine: String {
        var parts: [String] = []
        if record.status == "failed" {
            parts.append("failed")
        } else {
            parts.append(record.reviewKind)
            let count = record.changedFields.count
            if record.reviewKind != "update" && count > 0 {
                parts.append("\(count) field\(count == 1 ? "" : "s")")
            }
        }
        if record.confidence > 0 {
            parts.append("confidence \(Int((record.confidence * 100).rounded()))%")
        }
        if let notes = record.page_check, !notes.isEmpty {
            parts.append("page check \(notes.count)")
        }
        return parts.joined(separator: " · ")
    }
}

/// A result's actions as words, like links in the site's text. The blue one
/// moves the work on: accept, or retry a failed import.
private struct EntryActions: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    let record: ProposedRecord
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if record.status == "failed" || hasAccessError {
                if hasAccessError {
                    Button("settings") { presentSettingsWindow(openWindow) }
                        .buttonStyle(SiteTextButtonStyle())
                }
                Button("retry") {
                    select()
                    model.retrySelectedRecord()
                }
                .buttonStyle(SiteTextButtonStyle(emphasis: true))
                .disabled(!model.canRetry(record))
                .help("Import this page again (⇧⌘R)")
            } else if record.status == "accepted" {
                Text("accepted")
                    .font(SiteStyle.mono(12.5))
                    .foregroundStyle(SiteStyle.accent)
            } else {
                Button("accept") {
                    select()
                    model.acceptSelectedRecord()
                }
                .buttonStyle(SiteTextButtonStyle(emphasis: true))
                .disabled(!model.canAccept(record))
                .help("Accept this work for publishing (⌘↩)")
            }
            if record.status != "failed" {
                Button("edit") {
                    select()
                    model.beginEditingSelectedRecord()
                }
                .buttonStyle(SiteTextButtonStyle())
                .disabled(!model.canEdit(record))
                .help("Correct the fields (⌘E)")
            }
            Button("remove") {
                select()
                model.requestDeleteSelectedRecord()
            }
            .buttonStyle(SiteTextButtonStyle())
            .disabled(!model.canDelete(record))
            .help("Remove from this run (⌘⌫)")
            if let url = webURL(record.url) {
                Button("page ↗") { NSWorkspace.shared.open(url) }
                    .buttonStyle(SiteTextButtonStyle())
                    .help(record.url)
            }
        }
        .fixedSize()
    }

    private var hasAccessError: Bool {
        record.error_code == "openai_authentication_failed" || record.error_code == "openai_permission_denied"
    }
}

/// The helper's note on a result: a failed import, a rejected key, or what to
/// check. The code tone with a rule at its left, like a quoted line.
private struct EntryNote: View {
    let record: ProposedRecord
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(SiteStyle.mono(12, medium: true))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(message)
                .font(SiteStyle.text(13.5))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(.vertical, 10)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .background(SiteStyle.code)
        .overlay(alignment: .leading) {
            Rectangle().fill(record.status == "failed" ? SiteStyle.primary : SiteStyle.rule).frame(width: 2)
        }
    }

    private var title: String {
        if record.error_code == "openai_authentication_failed" { return "openai key rejected" }
        if record.error_code == "openai_permission_denied" { return "openai access denied" }
        return record.status == "failed" ? "import failed" : "review note"
    }
}

/// `.md`: the work as aaajiao.md will show it, label and value per line,
/// with removed words struck through and added words in blue.
private struct EntryReading: View {
    let record: ProposedRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(record.reviewParagraphs) { paragraph in
                VStack(alignment: .leading, spacing: 4) {
                    Text(paragraphText(paragraph))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 560, alignment: .leading)
                    if let note = paragraph.note {
                        PageCheckNoteView(note: note)
                    }
                }
            }
            if let note = record.pageCheckNote(for: .titleCN) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(RecordField.titleCN.documentLabel):")
                        .font(SiteStyle.mono(12.5))
                        .foregroundStyle(SiteStyle.tertiary)
                    PageCheckNoteView(note: note)
                }
            }
            EntryImages(record: record).padding(.top, 14)
        }
    }

    private func paragraphText(_ paragraph: ReviewParagraph) -> AttributedString {
        var label = AttributedString("\(paragraph.label): ")
        let labelFont: Font = SiteStyle.mono(12.5)
        let labelColor: Color = SiteStyle.tertiary
        label.font = labelFont
        label.foregroundColor = labelColor

        var value: AttributedString
        if paragraph.changes.isEmpty {
            value = AttributedString("—")
            let emptyColor: Color = SiteStyle.tertiary
            value.foregroundColor = emptyColor
        } else if paragraph.isLink, paragraph.changes.allSatisfy({ $0.kind == .same }), let url = webURL(paragraph.proposedText) {
            value = AttributedString(paragraph.proposedText)
            let linkColor: Color = SiteStyle.accent
            value.foregroundColor = linkColor
            value.link = url
        } else {
            value = markedText(paragraph.changes, color: SiteStyle.secondary)
        }
        let valueFont: Font = SiteStyle.text(14)
        value.font = valueFont
        return label + value
    }
}

/// The site's `### 图片` with the images as a row of thumbnails; each opens
/// the original.
private struct EntryImages: View {
    let record: ProposedRecord

    var body: some View {
        let shown = record.links(in: .images)
        let links = uniqueLinks(shown.isEmpty ? record.links(in: .highResImages) : shown)
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                (Text("图片") + siteSuperscript("\(links.count)"))
                    .font(SiteStyle.mono(13.6))
                    .tracking(0.54)
                    .foregroundStyle(SiteStyle.tertiary)
                    .accessibilityLabel("图片, \(links.count) image\(links.count == 1 ? "" : "s")")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(Array(links.enumerated()), id: \.offset) { index, link in
                            if let url = webURL(link) {
                                Button { NSWorkspace.shared.open(url) } label: {
                                    DownsampledImage(url: url, maxPixelSize: 400, contentMode: .fill)
                                        .frame(width: 150, height: 104)
                                        .clipped()
                                        .overlay(Rectangle().strokeBorder(SiteStyle.rule, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .help("Open image \(index + 1) at full size")
                                .accessibilityLabel("\(record.displayTitle), image \(index + 1) of \(links.count)")
                            }
                        }
                    }
                }
                .frame(height: 104)
            }
        }
    }
}

/// `diff`: only what changes, each field as a removed line and an added line,
/// as in a commit.
private struct EntryChanges: View {
    let record: ProposedRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if record.is_update && !record.showsChanges {
                Text("The published values were not saved with this result. Import it again to compare.")
                    .font(SiteStyle.text(13.5))
                    .foregroundStyle(SiteStyle.secondary)
            } else if record.changedFields.isEmpty {
                Text("no change · the fields match the published data")
                    .font(SiteStyle.mono(12.5))
                    .foregroundStyle(SiteStyle.tertiary)
            } else {
                ForEach(record.changedFields) { field in
                    let old = record.baselineValue(for: field) ?? ""
                    let new = record.value(for: field)
                    let changes = record.is_update
                        ? textChanges(from: old, to: new, granularity: field.diffGranularity)
                        : [TextChange(kind: .same, text: new)]
                    VStack(alignment: .leading, spacing: 4) {
                        Text(field.documentLabel)
                            .font(SiteStyle.mono(12))
                            .foregroundStyle(SiteStyle.tertiary)
                        if field == .images || field == .highResImages {
                            ListChanges(old: record.is_update ? old : "", new: new)
                        } else {
                            if record.is_update {
                                DiffLine(isAdded: false, text: oneSide(changes, dropping: .added), isEmpty: old.isEmpty)
                            }
                            DiffLine(isAdded: true, text: oneSide(changes, dropping: .removed), isEmpty: new.isEmpty)
                        }
                        if let note = record.pageCheckNote(for: field) {
                            PageCheckNoteView(note: note)
                        }
                    }
                }
            }
            ForEach(unchangedNotes, id: \.field) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.recordField?.documentLabel ?? note.field)
                        .font(SiteStyle.mono(12))
                        .foregroundStyle(SiteStyle.tertiary)
                    PageCheckNoteView(note: note)
                }
            }
        }
    }

    /// Page-check notes on fields this result does not change.
    private var unchangedNotes: [PageCheckNote] {
        let changed = Set(record.changedFields.map(\.rawValue))
        return (record.page_check ?? []).filter { !changed.contains($0.field) }
    }

    private func oneSide(_ changes: [TextChange], dropping dropped: TextChange.Kind) -> AttributedString {
        markedText(changes.filter { $0.kind != dropped }, color: SiteStyle.secondary)
    }
}

/// An image list's changes, one line per image: the images taken out, the
/// images put in, and how many stay. A long URL is shortened at its start,
/// where every image's address is the same, so each line is one image and
/// its file name shows.
private struct ListChanges: View {
    let old: String
    let new: String

    var body: some View {
        let oldLines = lines(old)
        let newLines = lines(new)
        let removed = oldLines.filter { !newLines.contains($0) }
        let added = newLines.filter { !oldLines.contains($0) }
        let kept = newLines.count - added.count
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(removed.enumerated()), id: \.offset) { _, line in
                DiffLine(isAdded: false, text: markedText([TextChange(kind: .removed, text: line)], color: SiteStyle.secondary), isEmpty: false, isSingleLine: true)
                    .help(line)
            }
            ForEach(Array(added.enumerated()), id: \.offset) { _, line in
                DiffLine(isAdded: true, text: markedText([TextChange(kind: .added, text: line)], color: SiteStyle.secondary), isEmpty: false, isSingleLine: true)
                    .help(line)
            }
            if newLines.isEmpty && !oldLines.isEmpty && added.isEmpty {
                DiffLine(isAdded: true, text: AttributedString(), isEmpty: true)
            }
            if removed.isEmpty && added.isEmpty {
                Text("the same images in another order")
                    .font(SiteStyle.mono(12))
                    .foregroundStyle(SiteStyle.tertiary)
            } else if kept > 0 {
                Text("\(kept) unchanged")
                    .font(SiteStyle.mono(12))
                    .foregroundStyle(SiteStyle.tertiary)
            }
        }
    }

    private func lines(_ value: String) -> [String] {
        value.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

private struct DiffLine: View {
    let isAdded: Bool
    let text: AttributedString
    let isEmpty: Bool
    var isSingleLine = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(isAdded ? "+" : "−")
                .font(SiteStyle.mono(13))
                .foregroundStyle(isAdded ? SiteStyle.accent : SiteStyle.tertiary)
            Group {
                if isEmpty {
                    Text("(empty)").font(SiteStyle.mono(12)).foregroundStyle(SiteStyle.tertiary)
                } else if isSingleLine {
                    Text(text).font(SiteStyle.mono(12)).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                } else {
                    Text(text).font(SiteStyle.text(14)).lineSpacing(3).textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isAdded ? SiteStyle.paperRaised : SiteStyle.code)
        .overlay(alignment: .leading) {
            // In dark mode the two fills are close; the rule tells them apart.
            Rectangle().fill(isAdded ? SiteStyle.accent : SiteStyle.rule).frame(width: 2)
        }
        .frame(maxWidth: 560 + 26, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isAdded ? "Proposed" : "Published")
    }
}

/// `json`: the fields this result writes to `aaajiao_works.json`, coloured as
/// the curl tab colours a response.
private struct EntryJSON: View {
    let record: ProposedRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("aaajiao_works.json")
                .font(SiteStyle.mono(12))
                .foregroundStyle(SiteStyle.tertiary)
            Text(highlighted)
                .font(SiteStyle.mono(12))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .siteCodeBlock()
        }
    }

    private var highlighted: AttributedString {
        var result = AttributedString()
        for token in record.publishedJSONTokens {
            var part = AttributedString(token.text)
            let color: Color
            switch token.kind {
            case .key: color = SiteStyle.jsonKey
            case .string: color = SiteStyle.jsonString
            case .punctuation: color = SiteStyle.tertiary
            }
            part.foregroundColor = color
            result += part
        }
        return result
    }
}

/// Earlier failures of a result, folded away until asked for.
private struct EntryHistory: View {
    let history: [RecordError]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("import history · \(history.count) issue\(history.count == 1 ? "" : "s") \(isExpanded ? "−" : "+")") {
                isExpanded.toggle()
            }
            .buttonStyle(SiteTextButtonStyle(size: 12))
            if isExpanded {
                ForEach(Array(history.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.at).font(SiteStyle.mono(11)).foregroundStyle(SiteStyle.tertiary)
                        Text(entry.message)
                            .font(SiteStyle.text(13))
                            .foregroundStyle(SiteStyle.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                }
            }
        }
    }
}

/// What the page check took out of a field, under that field: the check's
/// words, then the extraction's own text struck through. It is not published.
private struct PageCheckNoteView: View {
    let note: PageCheckNote

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.documentSummary)
                .font(SiteStyle.mono(11.5))
                .foregroundStyle(SiteStyle.tertiary)
            Text(note.value)
                .font(SiteStyle.text(12.5))
                .strikethrough()
                .foregroundStyle(SiteStyle.tertiary)
                .lineLimit(8)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(SiteStyle.rule).frame(width: 1) }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(note.fieldLabel): \(note.summary) \(note.value)")
    }
}

/// A value with this result's changes marked as the document marks them:
/// removed words struck through on the code tone, added words in blue.
private func markedText(_ changes: [TextChange], color: Color) -> AttributedString {
    var result = AttributedString()
    for change in changes {
        var part = AttributedString(change.text)
        switch change.kind {
        case .same:
            part.foregroundColor = color
        case .removed:
            let removedColor: Color = SiteStyle.tertiary
            let removedBackground: Color = SiteStyle.code
            let strike: Text.LineStyle = .single
            part.foregroundColor = removedColor
            part.backgroundColor = removedBackground
            part.strikethroughStyle = strike
        case .added:
            let addedColor: Color = SiteStyle.accent
            part.foregroundColor = addedColor
        }
        result += part
    }
    return result
}

// MARK: - Sheets

/// Correcting a result's fields, on the paper tone: the site's labels over
/// plain fields, save at the bottom right.
struct RecordEditorSheet: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("EDIT")
                    .font(SiteStyle.mono(13))
                    .tracking(0.5)
                    .foregroundStyle(SiteStyle.tertiary)
                Text(model.selectedRecord?.displayTitle ?? "")
                    .font(SiteStyle.mono(17.6, medium: true))
                    .lineLimit(2)
                Text("Saved corrections go back to review. Accept the work when it reads right.")
                    .font(SiteStyle.text(13))
                    .foregroundStyle(SiteStyle.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
            SiteRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(editorFields) { field in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(editorLabel(for: field))
                                .font(SiteStyle.mono(12))
                                .foregroundStyle(SiteStyle.tertiary)
                            if field.isMultiline {
                                TextEditor(text: binding(for: field))
                                    .font(isImageField(field) ? SiteStyle.mono(12) : SiteStyle.text(14))
                                    .scrollContentBackground(.hidden)
                                    .frame(minHeight: field.rawValue.hasPrefix("description") ? 120 : 70)
                                    .padding(6)
                                    .background(SiteStyle.paperRaised)
                                    .overlay(Rectangle().strokeBorder(SiteStyle.rule, lineWidth: 1))
                                    .accessibilityLabel(field.label)
                            } else {
                                TextField("", text: binding(for: field))
                                    .textFieldStyle(.plain)
                                    .font(SiteStyle.text(14))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(SiteStyle.paperRaised)
                                    .overlay(Rectangle().strokeBorder(SiteStyle.rule, lineWidth: 1))
                                    .accessibilityLabel(field.label)
                            }
                            if isImageField(field) {
                                Text(imageFieldHint)
                                    .font(SiteStyle.text(12))
                                    .foregroundStyle(SiteStyle.secondary)
                            }
                        }
                    }
                }
                .padding(28)
            }
            .scrollIndicators(.visible)
            .overlay(alignment: .bottom) {
                // More fields follow below the first screen: the last visible
                // one fades into the paper instead of ending at the rule.
                LinearGradient(colors: [SiteStyle.paper.opacity(0), SiteStyle.paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: 16)
                    .allowsHitTesting(false)
            }
            .disabled(model.isBusy)
            SiteRule()
            HStack(spacing: 12) {
                Button("cancel") { model.cancelRecordEditing() }
                    .buttonStyle(SiteButtonStyle(kind: .quiet))
                    .disabled(model.isBusy)
                    .keyboardShortcut(.cancelAction)
                Text(model.recordEditorError)
                    .font(SiteStyle.text(12.5))
                    .lineLimit(3)
                Spacer()
                if model.isBusy {
                    Text("saving…").font(SiteStyle.mono(12.5)).foregroundStyle(SiteStyle.tertiary)
                }
                Button("save ⌘S") { model.saveRecordEdits() }
                    .buttonStyle(SiteButtonStyle(kind: .primary))
                    .disabled(!model.canSaveRecordEdits)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
        }
        .frame(width: 640, height: 680)
        .background(SiteStyle.paper)
        .foregroundStyle(SiteStyle.primary)
        .tint(SiteStyle.accent)
        .interactiveDismissDisabled()
    }

    /// Most records hold the same list in Images and High-resolution images;
    /// the editor then shows one field and keeps both lists equal.
    private var editorFields: [RecordField] {
        model.recordEditorImagesLinked ? RecordField.allCases.filter { $0 != .highResImages } : RecordField.allCases
    }

    private func isImageField(_ field: RecordField) -> Bool {
        field == .images || field == .highResImages
    }

    private func editorLabel(for field: RecordField) -> String {
        field == .images && !model.recordEditorImagesLinked ? "图片 · shown on the site" : field.documentLabel
    }

    private var imageFieldHint: String {
        model.recordEditorImagesLinked
            ? "One image URL per line. Remove a line to remove that image. The full-resolution list is kept the same."
            : "One image URL per line. Remove a line to remove that image."
    }

    private func binding(for field: RecordField) -> Binding<String> {
        Binding(get: { model.recordEditorValues[field.rawValue] ?? "" }, set: { model.setRecordEditorValue($0, for: field) })
    }
}

/// Publishing, written as a commit: how many works go to which repository and
/// branch, each work marked `+` new or `~` changed, and the files it writes.
struct ApplyReviewSheet: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("PUBLISH")
                .font(SiteStyle.mono(13))
                .tracking(0.5)
                .foregroundStyle(SiteStyle.tertiary)
            if let preview = model.currentApplyPreview {
                Text("\(preview.accepted_count) work\(preview.accepted_count == 1 ? "" : "s") → \(repositoryName) · \(model.settings.baseline_branch ?? "main")")
                    .font(SiteStyle.mono(14))
                Group {
                    if acceptedRecords.count > 7 {
                        ScrollView { workList }.frame(height: 170)
                    } else {
                        workList
                    }
                }
                .accessibilityLabel("Works in this publication")
                HStack(spacing: 8) {
                    Text("files")
                    ForEach(Array(fileNames(preview).enumerated()), id: \.offset) { index, name in
                        if index > 0 { Text("·") }
                        Text(name)
                    }
                }
                .font(SiteStyle.mono(12))
                .foregroundStyle(SiteStyle.tertiary)
                .lineLimit(1)
                Text("If the same work changed on GitHub, publishing stops so you can review it. aaajiao.md shows the change within a few minutes.")
                    .font(SiteStyle.text(13))
                    .lineSpacing(3)
                    .foregroundStyle(SiteStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if (model.currentBatchDetail?.pending_count ?? 0) + (model.currentBatchDetail?.failed_count ?? 0) > 0 {
                    Text("Works still to review, and failed imports, stay in this run.")
                        .font(SiteStyle.text(13))
                        .foregroundStyle(SiteStyle.secondary)
                }
            }
            HStack(spacing: 12) {
                Button("cancel") { model.isShowingApplyConfirmation = false }
                    .buttonStyle(SiteButtonStyle(kind: .quiet))
                    .disabled(model.isBusy)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if model.isSyncingGitHub {
                    Text("publishing…").font(SiteStyle.mono(12.5)).foregroundStyle(SiteStyle.tertiary)
                }
                Button("publish ↩") { model.confirmApply() }
                    .buttonStyle(SiteButtonStyle(kind: .primary))
                    .disabled(!model.canConfirmGitHubSync)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
            if model.statusTone == .error && !model.isBusy {
                Text(model.statusMessage)
                    .font(SiteStyle.text(13))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(28)
        .frame(width: 540)
        .background(SiteStyle.paper)
        .foregroundStyle(SiteStyle.primary)
        .tint(SiteStyle.accent)
        .interactiveDismissDisabled(model.isBusy)
    }

    private var acceptedRecords: [ProposedRecord] {
        model.visibleCurrentRecords.filter { $0.status == "accepted" }
    }

    private var workList: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(acceptedRecords) { record in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(record.is_update ? "~" : "+").foregroundStyle(SiteStyle.accent)
                    Text(record.displayTitle).lineLimit(2)
                    Text(detail(for: record)).foregroundStyle(SiteStyle.tertiary)
                }
            }
        }
        .font(SiteStyle.mono(13))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fileNames(_ preview: ApplyPreview) -> [String] {
        preview.target_files.map { URL(fileURLWithPath: $0).lastPathComponent.trimmingCharacters(in: .whitespaces) }
    }

    private func detail(for record: ProposedRecord) -> String {
        guard record.is_update else { return "new" }
        let count = record.changedFields.count
        return record.showsChanges ? "\(count) field\(count == 1 ? "" : "s")" : "update"
    }

    /// `owner/name` from the repository's URL, or the URL as it is.
    private var repositoryName: String {
        guard let remote = model.settings.baseline_source_url, !remote.isEmpty else { return "GitHub" }
        var name = remote
        for prefix in ["https://github.com/", "git@github.com:"] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        if name.hasSuffix(".git") { name.removeLast(4) }
        return name
    }
}

// MARK: - Settings

/// Settings on the paper tone: the site's small upper-case headings, labels
/// in DM Mono at the left, fields with a rule beneath.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    heading("openai")
                    row("key") {
                        SecureField("", text: $model.settingsDraftOpenAIKey)
                            .siteField(size: 13, placeholder: "sk-…", isEmpty: model.settingsDraftOpenAIKey.isEmpty)
                            .accessibilityLabel("API key")
                    }
                    row("model") {
                        HStack(spacing: 2) {
                            ForEach(OpenAIModelPreset.allCases) { preset in
                                SiteTab(title: preset.displayName.lowercased(), isActive: model.settingsDraftOpenAIModelPreset == preset) {
                                    model.settingsDraftOpenAIModelPreset = preset
                                }
                            }
                        }
                    }
                    if model.settingsDraftOpenAIModelPreset == .custom {
                        row("name") {
                            TextField("", text: $model.settingsDraftCustomOpenAIModel)
                                .siteField(size: 13, placeholder: "model name", isEmpty: model.settingsDraftCustomOpenAIModel.isEmpty)
                                .accessibilityLabel("Custom model")
                        }
                    }
                    row("") {
                        HStack(spacing: 12) {
                            Button("check key") { model.checkOpenAIKey() }
                                .buttonStyle(SiteButtonStyle())
                                .disabled(!model.canCheckOpenAIKey)
                            if model.isCheckingOpenAIKey {
                                Text("checking…").font(SiteStyle.mono(12.5)).foregroundStyle(SiteStyle.tertiary)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if !model.keyValidationMessage.isEmpty {
                            Text(model.keyValidationMessage)
                                .foregroundStyle(validationColor)
                                .textSelection(.enabled)
                        }
                        if !model.canSaveSettings {
                            Text("Enter a custom model name to enable save.").foregroundStyle(SiteStyle.primary)
                        }
                        if model.isSettingsDirty {
                            Text("Unsaved changes. Check tests the key shown above; save uses it for future imports.")
                        }
                        Text("The key is kept in the Keychain, the model on this Mac.")
                    }
                    .font(SiteStyle.text(12.5))
                    .foregroundStyle(SiteStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 96)

                    heading("workspace")
                    row("published") {
                        if let url = model.baselineCommitURL {
                            Button("\(String((model.settings.baseline_commit ?? "").prefix(7))) ↗") { NSWorkspace.shared.open(url) }
                                .buttonStyle(SiteTextButtonStyle(size: 13))
                        } else {
                            Text(baselineLabel(model.settings.baseline_status)).font(SiteStyle.mono(13))
                        }
                    }
                    row("") {
                        HStack(spacing: 14) {
                            Button("show in finder") { model.openWorkspaceFolderOrCopyPath() }
                                .disabled(model.settings.workspace_path.isEmpty)
                            Button("get latest published data") {
                                presentImporterWindow(openWindow)
                                model.refreshWorkspaceBaseline()
                            }
                            .disabled(!model.canRefreshBaseline)
                            Button("reset…") {
                                presentImporterWindow(openWindow)
                                model.requestWorkspaceReset()
                            }
                            .disabled(model.isBusy || model.isShowingRecordEditor)
                        }
                        .buttonStyle(SiteTextButtonStyle(size: 12.5))
                    }

                    heading("about")
                    row("version") {
                        Text(AppVersionInfo.current.valueText).font(SiteStyle.mono(13))
                    }
                    Text("Import, review and publish aaajiao's works from a local workspace.")
                        .font(SiteStyle.text(12.5))
                        .foregroundStyle(SiteStyle.secondary)
                        .padding(.leading, 96)
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.visible)
            .overlay(alignment: .bottom) {
                // macOS hides overlay scroll bars until a scroll; when a new
                // key's messages push About below the rule, the fade says so.
                LinearGradient(colors: [SiteStyle.paper.opacity(0), SiteStyle.paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: 16)
                    .allowsHitTesting(false)
            }
            .disabled(model.isBusy || model.isShowingRecordEditor)
            SiteRule()
            if !model.settingsStatusMessage.isEmpty && model.settingsStatusMessage != model.keyValidationMessage {
                Text(model.settingsStatusMessage)
                    .font(SiteStyle.text(12.5))
                    .foregroundStyle(SiteStyle.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 18)
            }
            HStack(spacing: 14) {
                Button("remove key") { model.clearSavedKey() }
                    .buttonStyle(SiteTextButtonStyle())
                    .disabled(!model.hasSavedOpenAIKey && model.trimmedDraftOpenAIKey.isEmpty)
                Spacer()
                Button("revert") { model.revertSettings() }
                    .buttonStyle(SiteButtonStyle(kind: .quiet))
                    .disabled(!model.isSettingsDirty)
                Button(model.isSettingsDirty ? "save & close" : "done") {
                    if model.saveSettings() { closeSettingsWindow() }
                }
                .buttonStyle(SiteButtonStyle(kind: .primary))
                .disabled(!model.canSaveSettings)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
            .disabled(model.isBusy || model.isShowingRecordEditor)
        }
        .frame(width: 560, height: 560)
        .background(SiteStyle.paper.ignoresSafeArea())
        .foregroundStyle(SiteStyle.primary)
        .tint(SiteStyle.accent)
    }

    private var validationColor: Color {
        switch model.keyValidationTone {
        case .error: return SiteStyle.primary
        case .success: return SiteStyle.accent
        default: return SiteStyle.secondary
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased())
            .font(SiteStyle.mono(13))
            .tracking(0.5)
            .foregroundStyle(SiteStyle.tertiary)
            .padding(.top, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label)
                .font(SiteStyle.mono(12.5))
                .foregroundStyle(SiteStyle.tertiary)
                .frame(width: 96, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Menus

struct MenuBarMenuView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(model.busyStatusMessage ?? model.reviewStatusValue)
        Button("Open Importer") { presentImporterWindow(openWindow) }
        Button("Import URL…") {
            presentImporterWindow(openWindow)
            model.requestImportSheet()
        }
        .disabled(!model.canOpenImportSheet)
        Button("Check for Updates") {
            presentImporterWindow(openWindow)
            model.startSync()
        }
        .disabled(!model.canStartImport)
        if model.canCancelCurrentImport { Button("Stop Import") { model.cancelCurrentImport() } }
        Divider()
        Button("Settings…") { presentSettingsWindow(openWindow) }
        Text(AppVersionInfo.current.menuText)
        Button("Quit aaajiao Importer") { model.quitApplication() }
    }
}

struct AppCommands: Commands {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { presentSettingsWindow(openWindow) }.keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {
            Button("Import URL…") { presentImporterWindow(openWindow); model.requestImportSheet() }
                .keyboardShortcut("n", modifiers: .command).disabled(!model.canOpenImportSheet)
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Review Queue") { NotificationCenter.default.post(name: focusReviewSearchNotification, object: nil) }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(model.isShowingRecordEditor || model.isShowingImportSheet || model.isShowingApplyConfirmation)
        }
        CommandMenu("Actions") {
            Button("Reload Review Queue") { model.refreshFromUI() }
                .keyboardShortcut("r", modifiers: .command).disabled(model.isBusy || model.isShowingRecordEditor)
            Button("Check for Updates") { presentImporterWindow(openWindow); model.startSync() }
                .keyboardShortcut("i", modifiers: [.command, .shift]).disabled(!model.canStartImport)
            Button("Stop Import") { model.cancelCurrentImport() }.disabled(!model.canCancelCurrentImport)
            Divider()
            Button("Get Latest Published Data") { model.refreshWorkspaceBaseline() }
                .keyboardShortcut("r", modifiers: [.command, .option]).disabled(!model.canRefreshBaseline)
            Button("Publish Accepted Artworks…") { presentImporterWindow(openWindow); model.requestApply() }
                .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(!model.canRequestGitHubSync)
            Divider()
            Button("Show Workspace in Finder") { model.openWorkspaceFolderOrCopyPath() }
                .disabled(model.settings.workspace_path.isEmpty)
            Button("Discard Current Run…") { presentImporterWindow(openWindow); model.requestDiscardCurrentRun() }
                .disabled(!model.canDiscardCurrentRun)
            Button("Reset Workspace…") { presentImporterWindow(openWindow); model.requestWorkspaceReset() }
                .disabled(model.isBusy || model.isShowingRecordEditor)
        }
        CommandMenu("Review") {
            Button(model.acceptActionTitle) { model.acceptSelectedRecord() }
                .keyboardShortcut(.return, modifiers: .command).disabled(!model.canAcceptSelectedRecord)
            Button("Review Next Artwork") { model.selectNextPendingRecord() }
                .keyboardShortcut("]", modifiers: [.command, .option]).disabled(!model.canSelectNextPendingRecord)
            Button("Edit Fields…") { model.beginEditingSelectedRecord() }
                .keyboardShortcut("e", modifiers: .command).disabled(!model.canEditSelectedRecord)
            Button("Retry Import") { model.retrySelectedRecord() }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!model.canRetrySelectedRecord)
            Divider()
            Button("Open Source Page") { model.openSelectedRecordSourcePage() }
                .disabled(model.selectedRecordSourceURL == nil)
            Button("Remove from Review Queue…") { model.requestDeleteSelectedRecord() }
                .keyboardShortcut(.delete, modifiers: .command).disabled(!model.canDeleteSelectedRecord)
        }
        CommandGroup(replacing: .appTermination) {
            Button("Quit aaajiao Importer") { model.quitApplication() }.keyboardShortcut("q", modifiers: .command)
        }
    }
}

// MARK: - Helpers

private func webURL(_ value: String) -> URL? {
    guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
    return url
}

private func baselineLabel(_ status: String?) -> String {
    switch status {
    case "synced": return "published data"
    case "seed_fallback": return "bundled data"
    case "cached_fallback": return "saved published data"
    case "sync_skipped_pending_review": return "published data kept for review"
    default: return "published data unavailable"
    }
}

private func baselineDetail(_ settings: AppSettings) -> String {
    if settings.baseline_status == "cached_fallback" { return "GitHub is unavailable. Using the published data saved on this Mac." }
    if let error = settings.baseline_error, !error.isEmpty { return error }
    if settings.baseline_status == "sync_skipped_pending_review" { return "Finish or discard review results to refresh the baseline." }
    if settings.baseline_status == "seed_fallback" { return "Using bundled data. Refresh the baseline when GitHub is available." }
    return "Baseline needs attention."
}
