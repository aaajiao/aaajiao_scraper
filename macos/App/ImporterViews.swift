import AppKit
import SwiftUI

private let focusReviewSearchNotification = Notification.Name("AaajiaoImporter.FocusReviewSearch")

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if model.shouldShowStatusBanner { ContextBannerView() }
            GeometryReader { bounds in
                NavigationSplitView {
                    SidebarView()
                        .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 350)
                        // Native split items otherwise use the full list's fitting
                        // height as their minimum and clip controls in small windows.
                        .frame(minHeight: 0, maxHeight: .infinity)
                } detail: {
                    DetailColumnView()
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if model.hasSelectedRecord { SelectionActionBar() }
                        }
                        .frame(minHeight: 0, maxHeight: .infinity)
                }
                .frame(width: bounds.size.width, height: bounds.size.height)
            }
        }
        .frame(minWidth: 900, maxWidth: .infinity, minHeight: 620, maxHeight: .infinity)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.requestImportSheet() } label: {
                    Label("Import URL…", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .disabled(!model.canOpenImportSheet)
                .help("Import URL — Add one artwork for review (⌘N)")

                Button { model.startSync() } label: {
                    Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                        .labelStyle(.iconOnly)
                }
                .disabled(!model.canStartImport)
                .help("Check for Updates — Find new and changed artworks on eventstructure.com (⇧⌘I)")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { model.refreshFromUI() } label: { Label("Reload Review Queue", systemImage: "arrow.clockwise") }
                        .disabled(model.isBusy || model.isShowingRecordEditor)
                    Button { model.refreshWorkspaceBaseline() } label: { Label("Get Latest Published Data", systemImage: "arrow.down.circle") }
                        .disabled(!model.canRefreshBaseline)
                    Button { model.openWorkspaceFolderOrCopyPath() } label: { Label("Show Workspace in Finder", systemImage: "folder") }
                        .disabled(model.settings.workspace_path.isEmpty)
                    Divider()
                    Button("Discard Current Run…", role: .destructive) { model.requestDiscardCurrentRun() }
                        .disabled(!model.canDiscardCurrentRun)
                    Button("Reset Workspace…", role: .destructive) { model.requestWorkspaceReset() }
                        .disabled(model.isBusy || model.isShowingRecordEditor)
                } label: { Label("More", systemImage: "ellipsis") }
                .labelStyle(.iconOnly)
                .accessibilityLabel("More workspace actions")
                .help("More workspace actions")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.requestApply() } label: {
                    Label(publishAccessibilityLabel, systemImage: "arrow.up.circle")
                        .labelStyle(.iconOnly)
                }
                .disabled(!model.canRequestGitHubSync)
                .help(publishHelp)
                .accessibilityLabel(publishAccessibilityLabel)
            }
        }
        .sheet(isPresented: $model.isShowingImportSheet) { ImportURLSheet().environmentObject(model) }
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

    private var publishAccessibilityLabel: String {
        let count = model.currentBatchDetail?.accepted_count ?? 0
        return count > 0 ? "Publish \(count) accepted artwork\(count == 1 ? "" : "s") to GitHub" : "Publish accepted artworks to GitHub"
    }

    private var publishHelp: String {
        let count = model.currentBatchDetail?.accepted_count ?? 0
        return count > 0 ? "\(publishAccessibilityLabel) (⇧⌘P)" : "Publish — Accept an artwork to enable publishing (⇧⌘P)"
    }

}

private struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Review Queue").font(.headline)
                    Spacer()
                    Text("\(model.visibleCurrentRecords.count)")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                if !model.availableBatches.isEmpty {
                    Menu {
                        ForEach(model.availableBatches) { batch in
                            Button("\(batch.mode == "manual" ? "URL import" : "Site sync") · Run \(batch.id)") {
                                model.selectBatch(id: batch.id)
                            }
                        }
                    } label: {
                        HStack {
                            Label(model.hasCurrentRun ? model.currentRunTitle : "Choose review run", systemImage: "tray")
                            Spacer(minLength: 4)
                            if let id = model.currentBatchID { Text("#\(id)").foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(model.isBusy || model.isShowingRecordEditor)
                    .accessibilityLabel("Choose review run")
                }
                if let detail = model.currentBatchDetail, !model.visibleCurrentRecords.isEmpty {
                    HStack(spacing: 12) {
                        QueueCount(title: "To review", count: detail.pending_count, tint: .secondary)
                        QueueCount(title: "Accepted", count: detail.accepted_count, tint: .green)
                        QueueCount(title: "Failed", count: detail.failed_count, tint: .orange)
                    }
                    Text(model.reviewGuidance)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !model.visibleCurrentRecords.isEmpty {
                    TextField("Search title or URL", text: $model.searchText)
                        .textFieldStyle(.roundedBorder)
                        .focused($isSearchFocused)
                        .accessibilityLabel("Search review queue")
                    HStack {
                        Picker("Show", selection: $model.reviewFilter) {
                            ForEach(ReviewFilter.allCases) { filter in Text(filter.title).tag(filter) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .accessibilityLabel("Filter review status")
                        Spacer()
                        Text("\(model.filteredCurrentRecords.count) shown")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            Divider()
            List(selection: $model.selectedRecordID) {
                ForEach(model.filteredCurrentRecords) { record in
                    ReviewQueueRow(record: record, isSelected: model.selectedRecordID == record.id).tag(record.id)
                }
            }
            .listStyle(.sidebar)
            .frame(minHeight: 0, maxHeight: .infinity)
            .overlay {
                if model.filteredCurrentRecords.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: model.visibleCurrentRecords.isEmpty ? "tray" : "line.3.horizontal.decrease.circle")
                            .font(.title2).foregroundStyle(.secondary)
                        Text(model.visibleCurrentRecords.isEmpty ? "No artworks in review" : "No matching results")
                            .font(.headline)
                        Text(model.visibleCurrentRecords.isEmpty ? "Imported artworks will appear here." : "Try a different search or status filter.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if !model.visibleCurrentRecords.isEmpty && (!model.searchText.isEmpty || model.reviewFilter != .all) {
                            Button("Clear Filters") { model.searchText = ""; model.reviewFilter = .all }
                        }
                    }
                    .padding(20)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let url = model.baselineCommitURL {
                        Link(destination: url) { Label("Published data", systemImage: "arrow.up.right.square") }
                            .help("View the published data used for comparison")
                        Spacer()
                        Text(String((model.settings.baseline_commit ?? "").prefix(7)))
                            .foregroundStyle(.secondary).monospaced()
                    } else { Text(baselineLabel(model.settings.baseline_status)) }
                }
                HStack {
                    Label(openAIKeyTitle, systemImage: model.hasAuthenticationError ? "key.slash" : "key")
                        .foregroundStyle(model.hasAuthenticationError ? Color.red : Color.secondary)
                        .help(openAIKeyLabel)
                    Spacer()
                    Button { presentSettingsWindow(openWindow) } label: {
                        Label("Settings…", systemImage: "gearshape")
                            .labelStyle(.iconOnly)
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .help("Settings (⌘,)")
                    .accessibilityLabel("Settings")
                }
                if model.hasBaselineWarning {
                    Text(baselineDetail(model.settings)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.caption).padding(14)
        }
        .navigationTitle("Importer")
        .onReceive(NotificationCenter.default.publisher(for: focusReviewSearchNotification)) { _ in
            isSearchFocused = true
        }
    }

    private var openAIKeyLabel: String {
        if model.hasAuthenticationError { return "OpenAI API key rejected. Open Settings to update it." }
        if model.hasVerifiedOpenAIKey { return "OpenAI account access verified. Model permissions are checked during import." }
        return model.hasSavedOpenAIKey ? "OpenAI key saved; access has not been checked." : "OpenAI key required"
    }

    private var openAIKeyTitle: String {
        if !model.openAIAccessErrorMessage.isEmpty { return "API needs attention" }
        if model.hasVerifiedOpenAIKey { return "API checked" }
        return model.hasSavedOpenAIKey ? "API key saved" : "API key required"
    }
}

private struct QueueCount: View {
    let title: String
    let count: Int
    let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(count)").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ReviewQueueRow: View {
    let record: ProposedRecord
    let isSelected: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: recordStatusSymbol(record.status))
                .foregroundStyle(isSelected ? Color.primary : recordStatusTint(record.status)).frame(width: 16).padding(.top, 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(record.displayTitle).font(.body.weight(.medium)).lineLimit(2)
                if !record.title_cn.isEmpty && record.title_cn != record.displayTitle {
                    Text(record.title_cn).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 5) {
                    Text(recordStatusLabel(record.status))
                    if !record.year.isEmpty { Text("· \(record.year)") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(record.displayTitle), \(recordStatusLabel(record.status))")
    }
}

private struct DetailColumnView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Group {
            if let record = model.selectedRecord {
                RecordDetailView(record: record).id(record.id)
            } else {
                ReviewEmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The review column takes the website's paper and blue; the sidebar,
        // toolbar and sheets stay native. The paper runs under the action bar
        // at the bottom, not into the toolbar.
        .background(SiteStyle.paper, ignoresSafeAreaEdges: .bottom)
        .tint(SiteStyle.accent)
    }
}

private struct ReviewEmptyView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    private var hasHiddenRecords: Bool { !model.visibleCurrentRecords.isEmpty }
    private var isImporting: Bool { model.isImportingURL || model.isSyncingSite }
    private var hasNoUpdates: Bool {
        model.hasCompletedEmptySiteCheck && !model.isBusy
    }
    private var publicationNeedsAttention: Bool {
        guard let publication = model.lastPublication else { return false }
        return publication.needsLocalCleanup || publication.remainingCount == nil
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .light)).foregroundStyle(SiteStyle.tertiary)
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text(title).font(SiteStyle.mono(19, medium: true)).foregroundStyle(SiteStyle.primary)
                    .multilineTextAlignment(.center)
                Text(description).font(SiteStyle.text(14)).foregroundStyle(SiteStyle.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.isBusy {
                if hasHiddenRecords {
                    if model.filteredCurrentRecords.isEmpty {
                        Button("Show All Results") { model.searchText = ""; model.reviewFilter = .all }
                    } else if model.canSelectNextPendingRecord {
                        Button("Review Next Artwork") { model.selectNextPendingRecord() }
                            .buttonStyle(.borderedProminent)
                    }
                    if model.canRequestGitHubSync {
                        Button(model.gitHubSyncActionTitle) { model.requestApply() }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    if !hasNoUpdates, let publication = model.lastPublication {
                        if let url = publication.commitURL {
                            Link(destination: url) { Label("View on GitHub", systemImage: "arrow.up.right.square") }
                                .font(SiteStyle.mono(12))
                        }
                    }
                    if publicationNeedsAttention {
                        Button("Reload Review Queue") { model.refreshFromUI() }
                            .buttonStyle(.borderedProminent)
                    } else if !model.canRunProtectedActions || model.hasAuthenticationError {
                        Button(model.hasAuthenticationError ? "Open Settings…" : "Set Up API Key…") { presentSettingsWindow(openWindow) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        HStack(spacing: 12) {
                            Button("Check for Updates") { model.startSync() }
                                .buttonStyle(.borderedProminent).disabled(!model.canStartImport)
                            Button("Import URL…") { model.requestImportSheet() }
                                .disabled(!model.canOpenImportSheet)
                        }
                    }
                    if model.lastPublication == nil && !hasNoUpdates {
                        VStack(alignment: .leading, spacing: 12) {
                            workflowStep("1", title: "Import", detail: "Find website updates or add one artwork URL.")
                            workflowStep("2", title: "Review", detail: "Check the details, edit if needed, then accept.")
                            workflowStep("3", title: "Publish", detail: "Upload accepted artworks to GitHub.")
                        }
                        .padding(.top, 12)
                    }
                }
            }
        }
        .frame(maxWidth: 440)
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func workflowStep(_ number: String, title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(number).font(SiteStyle.mono(13)).foregroundStyle(SiteStyle.tertiary)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(SiteStyle.mono(13, medium: true)).foregroundStyle(SiteStyle.primary)
                Text(detail).font(SiteStyle.text(13)).foregroundStyle(SiteStyle.secondary)
            }
        }.accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if isImporting { return "tray.and.arrow.down" }
        if hasHiddenRecords { return "sidebar.left" }
        return hasNoUpdates || model.lastPublication != nil ? "checkmark.circle" : "tray.and.arrow.down"
    }
    private var title: String {
        if isImporting { return "Your results will appear here" }
        if hasHiddenRecords { return model.filteredCurrentRecords.isEmpty ? "No matching results" : "Choose an artwork to review" }
        if hasNoUpdates { return "No artwork changes to review" }
        if let publication = model.lastPublication { return publication.title }
        return "Bring your artwork archive up to date"
    }
    private var description: String {
        if isImporting { return "You can review each artwork after the import finishes." }
        if hasHiddenRecords { return model.reviewGuidance }
        if hasNoUpdates { return "No new or changed artwork data needs review. You can still import a specific URL." }
        if let publication = model.lastPublication { return "\(publication.changesDescription). \(publication.nextStep)" }
        return "Import from eventstructure.com, review locally, and publish when you are ready."
    }
}

private enum ReviewPane: Hashable {
    case details, changes, site
}

private struct RecordDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    let record: ProposedRecord
    @State private var pane = ReviewPane.details

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                if let message = record.error_message, !message.isEmpty {
                    errorNote(message)
                }

                if let notes = record.page_check, !notes.isEmpty {
                    Label {
                        Text(pageCheckSummary(notes))
                            .font(SiteStyle.text(13)).foregroundStyle(SiteStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "text.badge.minus").foregroundStyle(SiteStyle.tertiary)
                    }
                }

                Picker("Review view", selection: $pane) {
                    Text("Details").tag(ReviewPane.details)
                    Text("Changes").tag(ReviewPane.changes)
                    Text("On the Site").tag(ReviewPane.site)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)
                .help("Details: every field. Changes: what this result changes. On the Site: the work as aaajiao.md will show it.")

                switch pane {
                case .details:
                    RecordDetailsPane(record: record)
                case .changes:
                    RecordChangesView(record: record)
                case .site:
                    SitePreviewView(record: record)
                }

                if let history = record.error_history, !history.isEmpty {
                    DisclosureGroup("Import history · \(history.count) issue\(history.count == 1 ? "" : "s")") {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(history.enumerated()), id: \.offset) { _, entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.at).font(SiteStyle.mono(11)).foregroundStyle(SiteStyle.tertiary)
                                    Text(entry.message).font(SiteStyle.text(13)).foregroundStyle(SiteStyle.primary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    }
                    .font(SiteStyle.mono(12))
                    .foregroundStyle(SiteStyle.secondary)
                }
            }
            .frame(maxWidth: 880, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear { pane = record.is_update && record.status != "failed" ? .changes : .details }
        .navigationTitle("Importer")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(recordStatusLabel(record.status), systemImage: recordStatusSymbol(record.status))
                    .foregroundStyle(recordStatusTint(record.status))
                Text("·").foregroundStyle(SiteStyle.tertiary)
                Text(record.is_update ? "Artwork update" : "New artwork").foregroundStyle(SiteStyle.tertiary)
                Spacer()
                if record.confidence > 0 {
                    Text("Confidence \(record.confidence, format: .percent.precision(.fractionLength(0)))")
                        .foregroundStyle(SiteStyle.tertiary)
                        .help("AI confidence is a review hint; verify the artwork details before accepting.")
                }
            }
            .font(SiteStyle.mono(12))
            Text(record.displayTitle)
                .font(SiteStyle.mono(24, medium: true)).tracking(-0.2)
                .foregroundStyle(SiteStyle.primary)
                .textSelection(.enabled)
            if !record.title_cn.isEmpty && record.title_cn != record.displayTitle {
                Text(record.title_cn).font(SiteStyle.text(17)).foregroundStyle(SiteStyle.secondary).textSelection(.enabled)
            }
            if let url = webURL(record.url) {
                Link(destination: url) {
                    Text(record.url).lineLimit(1).truncationMode(.middle)
                }
                .font(SiteStyle.mono(12))
                .help("Open the artwork's page on eventstructure.com")
            }
        }
    }

    private func errorNote(_ message: String) -> some View {
        let isAccessError = record.error_code == "openai_authentication_failed" || record.error_code == "openai_permission_denied"
        return VStack(alignment: .leading, spacing: 10) {
            Label(record.error_code == "openai_authentication_failed" ? "OpenAI API key rejected" : (record.status == "failed" ? "Import failed" : "Review note"), systemImage: "exclamationmark.bubble")
                .font(SiteStyle.mono(13, medium: true)).foregroundStyle(SiteStyle.primary)
            Text(message).font(SiteStyle.text(14)).foregroundStyle(SiteStyle.primary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if isAccessError || record.status == "failed" {
                HStack {
                    if isAccessError {
                        Button("Open Settings") { presentSettingsWindow(openWindow) }
                    }
                    Button("Retry Import") { model.retrySelectedRecord() }
                        .disabled(!model.canRetrySelectedRecord)
                }
            }
        }
        .padding(.vertical, 14).padding(.leading, 16).padding(.trailing, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SiteStyle.code)
        .overlay(alignment: .leading) {
            Rectangle().fill(recordStatusTint(record.status)).frame(width: 2)
        }
    }
}

/// Every field of the result, labels in the site's monospaced style and values
/// left-aligned so long materials and credits read as text.
private struct RecordDetailsPane: View {
    let record: ProposedRecord

    private let detailFields: [RecordField] = [.year, .type, .materials, .size, .duration, .credits]

    private var shownFields: [RecordField] {
        detailFields.filter { !record.value(for: $0).isEmpty || record.pageCheckNote(for: $0) != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if !record.reviewImageLinks.isEmpty {
                ArtworkImagesView(record: record)
            }
            VStack(alignment: .leading, spacing: 12) {
                SiteHeading(title: "Artwork details")
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 12) {
                    ForEach(shownFields) { field in
                        GridRow {
                            Text(field.label)
                                .font(SiteStyle.mono(12)).foregroundStyle(SiteStyle.tertiary)
                                .gridColumnAlignment(.leading)
                            FieldValue(record: record, field: field)
                        }
                    }
                    if let video = webURL(record.value(for: .videoLink)) {
                        GridRow {
                            Text("Video").font(SiteStyle.mono(12)).foregroundStyle(SiteStyle.tertiary)
                            Link(record.value(for: .videoLink), destination: video).font(SiteStyle.text(14))
                        }
                    }
                }
            }
            DescriptionBlock(title: "Description · English", record: record, field: .descriptionEN)
            DescriptionBlock(title: "Description · 中文", record: record, field: .descriptionCN)
            if let note = record.pageCheckNote(for: .titleCN) {
                VStack(alignment: .leading, spacing: 8) {
                    SiteHeading(title: RecordField.titleCN.label)
                    PageCheckNoteView(note: note)
                }
            }
        }
    }
}

private struct FieldValue: View {
    let record: ProposedRecord
    let field: RecordField

    var body: some View {
        let value = record.value(for: field)
        VStack(alignment: .leading, spacing: 6) {
            Text(value.isEmpty ? "Not set" : value)
                .font(SiteStyle.text(14))
                .foregroundStyle(value.isEmpty ? SiteStyle.tertiary : SiteStyle.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let note = record.pageCheckNote(for: field) {
                PageCheckNoteView(note: note)
            }
        }
    }
}

private struct DescriptionBlock: View {
    let title: String
    let record: ProposedRecord
    let field: RecordField

    var body: some View {
        let text = record.value(for: field)
        let note = record.pageCheckNote(for: field)
        if !text.isEmpty || note != nil {
            VStack(alignment: .leading, spacing: 10) {
                SiteHeading(title: title)
                if !text.isEmpty {
                    Text(text)
                        .font(SiteStyle.text(14.5)).lineSpacing(5)
                        .foregroundStyle(SiteStyle.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 620, alignment: .leading)
                }
                if let note {
                    PageCheckNoteView(note: note)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What the page check took out of a field: shown struck through under it, so
/// the reviewer sees the extraction's own text and that it will not be published.
private struct PageCheckNoteView: View {
    let note: PageCheckNote

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.summary).font(SiteStyle.mono(11)).foregroundStyle(SiteStyle.tertiary)
            Text(note.value)
                .font(SiteStyle.text(13))
                .strikethrough()
                .foregroundStyle(SiteStyle.tertiary)
                .lineLimit(8)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) {
            Rectangle().fill(SiteStyle.rule).frame(width: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(note.fieldLabel): \(note.summary) \(note.value)")
    }
}

private struct ArtworkImagesView: View {
    let record: ProposedRecord
    private var links: [String] { record.reviewImageLinks }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SiteHeading(title: "Images", detail: "\(links.count)")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(links.enumerated()), id: \.offset) { index, link in
                        if let url = webURL(link) {
                            Link(destination: url) {
                                VStack(alignment: .leading, spacing: 6) {
                                    DownsampledImage(url: url, maxPixelSize: 400)
                                        .frame(width: 164, height: 124)
                                        .background(SiteStyle.code)
                                        .overlay(Rectangle().stroke(SiteStyle.rule, lineWidth: 1))
                                    Text("\(index + 1)").font(SiteStyle.mono(11)).foregroundStyle(SiteStyle.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            .help("Open image \(index + 1) at full size")
                            .accessibilityLabel("Open artwork image \(index + 1)")
                        }
                    }
                }.padding(.bottom, 4)
            }
            DisclosureGroup(record.hasSeparateHighResImages ? "Image URLs and full-resolution originals" : "Image URLs") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(record.allImageLinks.enumerated()), id: \.offset) { index, link in
                        if let url = webURL(link) {
                            Link("\(index + 1). \(link)", destination: url)
                        } else {
                            Text("\(index + 1). \(link)").textSelection(.enabled)
                        }
                    }
                }
                .font(SiteStyle.mono(11))
                .padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(SiteStyle.mono(12))
            .foregroundStyle(SiteStyle.secondary)
        }
    }
}

private struct RecordChangesView: View {
    let record: ProposedRecord
    private var changedFields: [RecordField] {
        RecordField.allCases.filter { record.value(for: $0) != (record.baselineValue(for: $0) ?? "") }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if record.is_update && record.baseline_available != true {
                Label("Original baseline unavailable", systemImage: "exclamationmark.triangle")
                    .font(SiteStyle.mono(14, medium: true)).foregroundStyle(.orange)
                Text("This result was imported before baseline snapshots were saved. Re-import it to compare against the current artwork data.")
                    .font(SiteStyle.text(14)).foregroundStyle(SiteStyle.secondary)
            } else if changedFields.isEmpty {
                Label("No field changes", systemImage: "checkmark.circle")
                    .font(SiteStyle.mono(14, medium: true)).foregroundStyle(SiteStyle.secondary)
                Text("The reviewed fields match the published data.").font(SiteStyle.text(14)).foregroundStyle(SiteStyle.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.is_update ? "\(changedFields.count) changed fields" : "New artwork · \(changedFields.count) populated fields")
                        .font(SiteStyle.mono(15, medium: true)).foregroundStyle(SiteStyle.primary)
                    Text(record.is_update
                         ? "Removed words are struck through, added words are marked in blue. You can correct fields before accepting."
                         : "The values this result will publish. You can correct fields before accepting.")
                        .font(SiteStyle.text(13)).foregroundStyle(SiteStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                SiteRule()
                ForEach(changedFields) { field in
                    FieldComparison(record: record, field: field)
                    SiteRule()
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One changed field: the published value with removed words struck through,
/// the proposed value with added words marked, and any page-check note.
private struct FieldComparison: View {
    let record: ProposedRecord
    let field: RecordField

    var body: some View {
        let old = record.baselineValue(for: field) ?? ""
        let new = record.value(for: field)
        let changes = record.is_update
            ? textChanges(from: old, to: new, granularity: field.diffGranularity)
            : [TextChange(kind: .same, text: new)]
        VStack(alignment: .leading, spacing: 8) {
            Text(field.label).font(SiteStyle.mono(12)).foregroundStyle(SiteStyle.tertiary)
            if record.is_update {
                ComparisonValue(title: "Published", changes: changes, side: .published, isEmpty: old.isEmpty)
            }
            ComparisonValue(title: "Proposed", changes: changes, side: .proposed, isEmpty: new.isEmpty)
            if let note = record.pageCheckNote(for: field) {
                PageCheckNoteView(note: note)
            }
        }
        .padding(.vertical, 6)
    }
}

private enum ComparisonSide {
    case published, proposed
}

private struct ComparisonValue: View {
    let title: String
    let changes: [TextChange]
    let side: ComparisonSide
    let isEmpty: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(SiteStyle.mono(11)).textCase(.uppercase).tracking(0.6)
                .foregroundStyle(SiteStyle.tertiary)
                .frame(width: 84, alignment: .leading)
            Group {
                if isEmpty {
                    Text(side == .proposed ? "Empty / removed" : "Not set").foregroundStyle(SiteStyle.tertiary)
                } else {
                    Text(marked)
                }
            }
            .font(SiteStyle.text(14))
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(side == .proposed ? SiteStyle.paperRaised : SiteStyle.code)
        .accessibilityElement(children: .combine)
    }

    /// The value on this side, with this side's changes marked.
    private var marked: AttributedString {
        var result = AttributedString()
        for change in changes {
            var part = AttributedString(change.text)
            switch (change.kind, side) {
            case (.same, _):
                let color: Color = SiteStyle.primary
                part.foregroundColor = color
            case (.removed, .published):
                let color: Color = SiteStyle.secondary
                let background: Color = SiteStyle.rule
                let strike: Text.LineStyle = .single
                part.foregroundColor = color
                part.backgroundColor = background
                part.strikethroughStyle = strike
            case (.added, .proposed):
                let color: Color = SiteStyle.accent
                let background: Color = SiteStyle.accent.opacity(0.12)
                part.foregroundColor = color
                part.backgroundColor = background
            default:
                continue
            }
            result += part
        }
        return result
    }
}

/// The work as aaajiao.md will show it once published: the site's title rule,
/// labels, text column and images, from the same values the publication uses.
private struct SitePreviewView: View {
    let record: ProposedRecord

    var body: some View {
        let layout = record.siteLayout
        VStack(alignment: .leading, spacing: 0) {
            Text("How this work will read on aaajiao.md once published")
                .font(SiteStyle.mono(11)).foregroundStyle(SiteStyle.tertiary)
                .padding(.bottom, 20)
            Text(layout.title)
                .font(SiteStyle.mono(17.5, medium: true)).tracking(-0.2)
                .foregroundStyle(SiteStyle.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)
            SiteRule().padding(.bottom, 12)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(layout.paragraphs) { paragraph in
                    Text(siteParagraphText(paragraph))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
            if !layout.images.isEmpty {
                Text("图片").font(SiteStyle.mono(13.5)).tracking(0.5).foregroundStyle(SiteStyle.tertiary)
                    .padding(.top, 24).padding(.bottom, 8)
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(layout.images.enumerated()), id: \.offset) { index, link in
                        if let url = webURL(link) {
                            DownsampledImage(url: url, maxPixelSize: 1800)
                                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                                .overlay(RoundedRectangle(cornerRadius: 2).stroke(SiteStyle.rule, lineWidth: 1))
                                .accessibilityLabel("\(layout.title) \(index + 1)/\(layout.images.count)")
                        }
                    }
                }
            }
            SiteRule().padding(.top, 32)
        }
    }

    /// "Label: value", the label in the site's small monospaced grey, the value
    /// in its text face; links in the site's blue.
    private func siteParagraphText(_ paragraph: SiteParagraph) -> AttributedString {
        var label = AttributedString("\(paragraph.label): ")
        let labelFont: Font = SiteStyle.mono(12.5)
        let labelColor: Color = SiteStyle.tertiary
        label.font = labelFont
        label.foregroundColor = labelColor

        var value = AttributedString(paragraph.value)
        let valueFont: Font = SiteStyle.text(14.5)
        value.font = valueFont
        if paragraph.isLink, let url = webURL(paragraph.value) {
            let linkColor: Color = SiteStyle.accent
            value.foregroundColor = linkColor
            value.link = url
        } else {
            let valueColor: Color = SiteStyle.secondary
            value.foregroundColor = valueColor
        }
        return label + value
    }
}

private struct SelectionActionBar: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.selectedRecord?.status == "accepted" {
                Label("Accepted locally. Publish to add this artwork to GitHub.", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Menu {
                    Button { model.openSelectedRecordSourcePage() } label: { Label("Open Source Page", systemImage: "arrow.up.right.square") }
                    Button {
                        guard let record = model.selectedRecord else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(record.url, forType: .string)
                    } label: { Label("Copy URL", systemImage: "doc.on.doc") }
                } label: { Label("More artwork actions", systemImage: "ellipsis") }
                .labelStyle(.iconOnly)
                .help("More artwork actions: open the source page or copy its URL")
                .accessibilityLabel("More artwork actions")
                .fixedSize()
                Button(role: .destructive) { model.requestDeleteSelectedRecord() } label: {
                    Label("Remove from Review Queue…", systemImage: "trash")
                        .labelStyle(.iconOnly).frame(minWidth: 20)
                }
                    .disabled(!model.canDeleteSelectedRecord)
                    .help("Remove from review queue (⌘⌫)")
                Button { model.beginEditingSelectedRecord() } label: {
                    Label("Edit Fields…", systemImage: "square.and.pencil")
                        .labelStyle(.iconOnly).frame(minWidth: 20)
                }
                    .disabled(!model.canEditSelectedRecord)
                    .help("Edit artwork fields (⌘E)")
                Spacer(minLength: 8)
                if model.selectedRecord?.status == "failed" || model.selectedRecord?.error_code == "openai_authentication_failed" || model.selectedRecord?.error_code == "openai_permission_denied" {
                    Button("Retry Import") { model.retrySelectedRecord() }
                        .buttonStyle(.borderedProminent).disabled(!model.canRetrySelectedRecord)
                } else if model.selectedRecord?.status == "accepted" {
                    if model.canSelectNextPendingRecord {
                        Button("Review Next") { model.selectNextPendingRecord() }
                            .buttonStyle(.borderedProminent)
                            .help("Show the next artwork awaiting review")
                    } else {
                        Button(model.gitHubSyncActionTitle) { model.requestApply() }
                            .buttonStyle(.borderedProminent).disabled(!model.canRequestGitHubSync)
                    }
                } else {
                    Button(model.acceptActionTitle) { model.acceptSelectedRecord() }
                        .buttonStyle(.borderedProminent).disabled(!model.canAcceptSelectedRecord)
                        .help("Accept this artwork for publishing (⌘Return)")
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14).background(.bar)
        .tint(SiteStyle.accent)
    }
}

private struct ContextBannerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        HStack(spacing: 12) {
            if model.isBusy { ProgressView().controlSize(.small) }
            else { Image(systemName: icon).foregroundStyle(tint) }
            VStack(alignment: .leading, spacing: 4) {
                if let busy = model.busyStatusMessage {
                    Text(busy).font(.callout.weight(.medium))
                    if let progress = model.syncProgress, progress.total > 0 {
                        ProgressView(value: Double(progress.completed), total: Double(progress.total)).frame(maxWidth: 240)
                    }
                    if !model.syncCurrentURL.isEmpty {
                        Text(model.syncCurrentURL).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    if model.canCancelCurrentImport {
                        Text("Stopping keeps completed results for review.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text(message).font(.callout).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if model.canCancelCurrentImport {
                Button("Stop Import") { model.cancelCurrentImport() }
            } else if model.isCancellingImport {
                Text("Stopping…").font(.caption).foregroundStyle(.secondary)
            }
            if !model.hasSavedOpenAIKey || !model.openAIAccessErrorMessage.isEmpty {
                Button("Settings…") { presentSettingsWindow(openWindow) }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
        .background(Color(nsColor: .controlBackgroundColor))
    }
    private var message: String {
        if !model.openAIAccessErrorMessage.isEmpty { return model.openAIAccessErrorMessage }
        if model.hasKeychainAccessFailure { return "The OpenAI key could not be read. Unlock Keychain and try again." }
        if !model.hasSavedOpenAIKey { return "Add your OpenAI key in Settings to import and validate artworks." }
        return model.statusMessage
    }
    private var tint: Color {
        if !model.openAIAccessErrorMessage.isEmpty { return .red }
        if !model.hasSavedOpenAIKey { return .orange }
        switch model.statusTone {
        case .error: return .red
        case .warning: return .orange
        case .success: return .green
        default: return .secondary
        }
    }
    private var icon: String {
        if model.hasAuthenticationError { return "key.slash" }
        if !model.openAIAccessErrorMessage.isEmpty { return "exclamationmark.triangle" }
        if !model.hasSavedOpenAIKey { return "key" }
        switch model.statusTone {
        case .error: return "xmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .success: return "checkmark.circle"
        default: return "info.circle"
        }
    }
}

private struct ImportURLSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isFieldFocused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Import artwork", systemImage: "plus.circle").font(.title2.weight(.semibold))
            Text("Paste an eventstructure.com artwork URL. The result will be saved for your review.").foregroundStyle(.secondary)
            TextField("https://eventstructure.com/artwork", text: $model.manualURL)
                .textFieldStyle(.roundedBorder).focused($isFieldFocused)
                .disabled(model.isImportingURL)
                .onSubmit { if model.canSubmitManualURL { model.submitURL() } }
            if let message = model.manualURLValidationMessage {
                Label(message, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange)
            }
            if !model.canRunProtectedActions {
                HStack {
                    Text("Set up an OpenAI key to enable import.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Settings…") {
                        model.cancelImportSheet()
                        presentSettingsWindow(openWindow)
                    }
                }
            }
            if model.isImportingURL {
                HStack { ProgressView().controlSize(.small); Text(model.isCancellingImport ? "Stopping import…" : "Importing and validating artwork…") }
                    .font(.callout)
            } else if model.statusTone == .error {
                Text(model.statusMessage).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button(model.isImportingURL ? "Stop Import" : "Cancel", role: .cancel) {
                    if model.isImportingURL { model.cancelCurrentImport() } else { model.cancelImportSheet() }
                }
                .disabled(model.isImportingURL && !model.canCancelCurrentImport)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Import") { model.submitURL() }
                    .buttonStyle(.borderedProminent).disabled(!model.canSubmitManualURL)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 500)
        .interactiveDismissDisabled(model.isImportingURL)
        .onAppear { isFieldFocused = true }
    }
}

private struct RecordEditorSheet: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Edit artwork fields").font(.title2.weight(.semibold))
                    Text("Saved corrections return to review. Accept the result when you are ready to publish.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(24)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(editorFields) { field in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(editorLabel(for: field)).font(.headline)
                            if field.isMultiline {
                                TextEditor(text: binding(for: field))
                                    .font(.body).frame(minHeight: field.rawValue.hasPrefix("description") ? 110 : 64)
                                    .padding(5)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                                    .accessibilityLabel(field.label)
                            } else {
                                TextField(field.label, text: binding(for: field)).textFieldStyle(.roundedBorder)
                                    .accessibilityLabel(field.label)
                            }
                            if ["images", "high_res_images"].contains(field.rawValue) {
                                Text(imageFieldHint(for: field)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.padding(24)
            }
            .disabled(model.isBusy)
            Divider()
            HStack {
                Button("Cancel", role: .cancel) { model.cancelRecordEditing() }
                    .disabled(model.isBusy).keyboardShortcut(.cancelAction)
                Text(model.recordEditorError).font(.caption).foregroundStyle(.red).lineLimit(3)
                Spacer()
                if model.isBusy { ProgressView().controlSize(.small) }
                Button("Save for Review") { model.saveRecordEdits() }
                    .buttonStyle(.borderedProminent).disabled(!model.canSaveRecordEdits)
                    .keyboardShortcut("s", modifiers: .command)
            }.padding(20)
        }
        .frame(width: 640, height: 680)
        .interactiveDismissDisabled()
    }
    /// Most records hold the same list in Images and High-resolution images;
    /// the editor then shows one field and keeps both lists equal.
    private var editorFields: [RecordField] {
        model.recordEditorImagesLinked ? RecordField.allCases.filter { $0 != .highResImages } : RecordField.allCases
    }

    private func editorLabel(for field: RecordField) -> String {
        field == .images && !model.recordEditorImagesLinked ? "Images (shown on the website)" : field.label
    }

    private func imageFieldHint(for field: RecordField) -> String {
        if model.recordEditorImagesLinked {
            return "One image URL per line. Remove a line to remove that image. The full-resolution list is kept the same."
        }
        return "One image URL per line. Remove a line to remove that image."
    }

    private func binding(for field: RecordField) -> Binding<String> {
        Binding(get: { model.recordEditorValues[field.rawValue] ?? "" }, set: { model.setRecordEditorValue($0, for: field) })
    }
}

private struct ApplyReviewSheet: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Publish accepted artworks", systemImage: "arrow.up.circle").font(.title2.weight(.semibold))
            if let preview = model.currentApplyPreview {
                HStack(spacing: 28) {
                    QueueCount(title: "Accepted", count: preview.accepted_count, tint: .primary)
                    QueueCount(title: "New", count: preview.new_count, tint: .primary)
                    QueueCount(title: "Updates", count: preview.updated_count, tint: .primary)
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(model.visibleCurrentRecords.filter { $0.status == "accepted" }) { record in
                            HStack(alignment: .firstTextBaseline) {
                                Text(record.displayTitle).lineLimit(2)
                                Spacer()
                                Text(record.is_update ? "Update" : "New").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 150)
                .accessibilityLabel("Artworks included in this publication")
                LabeledContent("Branch", value: model.settings.baseline_branch ?? "main")
                if let remote = model.settings.baseline_source_url, !remote.isEmpty {
                    LabeledContent("Repository") { Text(remote).font(.callout).multilineTextAlignment(.trailing).textSelection(.enabled) }
                }
                Text("These accepted artworks will be published to GitHub. If the same artwork changed there, publication stops so you can review the conflict.")
                    .font(.callout).foregroundStyle(.secondary)
                if (model.currentBatchDetail?.pending_count ?? 0) + (model.currentBatchDetail?.failed_count ?? 0) > 0 {
                    Label("Unreviewed and failed results will stay in this queue.", systemImage: "tray")
                        .font(.callout).foregroundStyle(.secondary)
                }
                DisclosureGroup("\(preview.target_files.count) files will be updated") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(preview.target_files, id: \.self) { path in
                            Text(URL(fileURLWithPath: path).lastPathComponent).font(.callout.monospaced())
                        }
                    }.padding(.top, 8)
                }.font(.callout)
            }
            HStack {
                Button("Cancel", role: .cancel) { model.isShowingApplyConfirmation = false }
                    .disabled(model.isBusy).keyboardShortcut(.cancelAction)
                Spacer()
                if model.isSyncingGitHub { ProgressView().controlSize(.small) }
                Button(model.isSyncingGitHub ? "Publishing…" : "Publish to GitHub") { model.confirmApply() }
                    .buttonStyle(.borderedProminent).disabled(!model.canConfirmGitHubSync)
                    .keyboardShortcut(.defaultAction)
            }
            if model.statusTone == .error && !model.isBusy {
                Text(model.statusMessage).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
        }.padding(28).frame(width: 520)
        .interactiveDismissDisabled(model.isBusy)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    SecureField("API key", text: $model.settingsDraftOpenAIKey)
                    Picker("Model", selection: $model.settingsDraftOpenAIModelPreset) {
                        ForEach(OpenAIModelPreset.allCases) { preset in Text(preset.displayName).tag(preset) }
                    }
                    if model.settingsDraftOpenAIModelPreset == .custom {
                        TextField("Custom model", text: $model.settingsDraftCustomOpenAIModel)
                    }
                    HStack {
                        Button("Check API Key") { model.checkOpenAIKey() }
                            .disabled(!model.canCheckOpenAIKey)
                        if model.isCheckingOpenAIKey { ProgressView().controlSize(.small) }
                    }
                } header: { Text("OpenAI") } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if !model.keyValidationMessage.isEmpty {
                            Text(model.keyValidationMessage)
                                .foregroundStyle(model.keyValidationTone == .error ? Color.red : (model.keyValidationTone == .success ? Color.green : Color.secondary))
                                .textSelection(.enabled)
                        }
                        if !model.canSaveSettings {
                            Text("Enter a custom model name to enable Save.").foregroundStyle(.orange)
                        }
                        if model.isSettingsDirty {
                            Text("Unsaved changes. Check tests the key shown above; Save & Close uses it for future imports.")
                        }
                        Text("Your API key is stored in macOS Keychain. Model selection is saved on this Mac.")
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: AppVersionInfo.current.valueText)
                    Text("Import, review, and publish artwork records from a local workspace.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(model.isBusy || model.isShowingRecordEditor)
            Divider()
            if !model.settingsStatusMessage.isEmpty && model.settingsStatusMessage != model.keyValidationMessage {
                Text(model.settingsStatusMessage).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top], 20)
            }
            HStack {
                Button("Remove Key", role: .destructive) { model.clearSavedKey() }
                    .disabled(!model.hasSavedOpenAIKey && model.trimmedDraftOpenAIKey.isEmpty)
                Spacer()
                Button("Revert Changes") { model.revertSettings() }.disabled(!model.isSettingsDirty)
                Button(model.isSettingsDirty ? "Save & Close" : "Done") {
                    if model.saveSettings() { closeSettingsWindow() }
                }
                .buttonStyle(.borderedProminent).disabled(!model.canSaveSettings)
                .keyboardShortcut(.defaultAction)
            }
            .padding(20).disabled(model.isBusy || model.isShowingRecordEditor)
        }
        .frame(width: 540, height: 500)
    }
}

struct MenuBarMenuView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(model.busyStatusMessage ?? model.reviewStatusValue)
        Button { presentImporterWindow(openWindow) } label: { Label("Open Importer", systemImage: "sidebar.left") }
        Button { presentImporterWindow(openWindow); model.requestImportSheet() } label: { Label("Import URL…", systemImage: "plus") }
            .disabled(!model.canOpenImportSheet)
        Button { presentImporterWindow(openWindow); model.startSync() } label: { Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath") }
            .disabled(!model.canStartImport)
        if model.canCancelCurrentImport { Button("Stop Import") { model.cancelCurrentImport() } }
        Divider()
        Button { presentSettingsWindow(openWindow) } label: { Label("Settings…", systemImage: "gearshape") }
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

private func webURL(_ value: String) -> URL? {
    guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
    return url
}

private func recordStatusLabel(_ status: String) -> String {
    switch status {
    case "accepted": return "Accepted"
    case "needs_review", "ready_for_review": return "To review"
    case "failed": return "Failed"
    default: return status.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
private func recordStatusSymbol(_ status: String) -> String {
    switch status {
    case "accepted": return "checkmark.circle.fill"
    case "failed": return "exclamationmark.circle"
    case "needs_review": return "circle.lefthalf.filled"
    default: return "circle"
    }
}
private func recordStatusTint(_ status: String) -> Color {
    switch status {
    case "accepted": return .green
    case "failed": return .red
    case "needs_review": return .orange
    default: return .secondary
    }
}
private func baselineLabel(_ status: String?) -> String {
    switch status {
    case "synced": return "GitHub baseline"
    case "seed_fallback": return "Bundled baseline"
    case "cached_fallback": return "Saved published data"
    case "sync_skipped_pending_review": return "Review baseline protected"
    default: return "Baseline unavailable"
    }
}
private func baselineDetail(_ settings: AppSettings) -> String {
    if settings.baseline_status == "cached_fallback" { return "GitHub is unavailable. Using the published data saved on this Mac." }
    if let error = settings.baseline_error, !error.isEmpty { return error }
    if settings.baseline_status == "sync_skipped_pending_review" { return "Finish or discard review results to refresh the baseline." }
    if settings.baseline_status == "seed_fallback" { return "Using bundled data. Refresh the baseline when GitHub is available." }
    return "Baseline needs attention."
}
