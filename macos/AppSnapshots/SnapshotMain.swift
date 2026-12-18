import AppKit
import CoreText
import Foundation
import SwiftUI

// Renders the importer's views to PNG files from the preview fixtures, without
// showing a window: every view is drawn in a borderless window that is never
// put on screen. Run it through `macos/Build/render_ui_snapshots.sh`.
//
// The production and preview entrypoints are excluded from this target, so the
// window actions they define are no-ops here.
let settingsWindowID = "settings"
let importerWindowID = "importer"
func presentSettingsWindow(_ openWindow: OpenWindowAction) {}
func presentImporterWindow(_ openWindow: OpenWindowAction) {}
func closeSettingsWindow() {}

@MainActor
private final class SnapshotPreferences {
    var key = "preview-placeholder-no-api-access"
    var modelSelection = OpenAIModelSelection(preset: .defaultPreset, customModel: "")

    var value: AppModelPreferences {
        AppModelPreferences(
            loadKey: { self.key.isEmpty ? .notFound : .found(self.key) },
            saveKey: { self.key = $0 },
            deleteKey: { self.key = "" },
            loadModel: { self.modelSelection },
            saveModel: { self.modelSelection = $0 }
        )
    }
}

@MainActor
private struct Snapshotter {
    let output: URL
    let scale: CGFloat

    /// Lets tasks, image loads and SwiftUI updates run, until `done` holds or
    /// the time is up.
    func settle(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end && !done() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// Draws `content` at `width` × `height` points. With `fit`, the canvas
    /// takes the view's own size instead, as a sheet has.
    func render<V: View>(_ name: String, width: CGFloat, height: CGFloat, dark: Bool = false, fit: Bool = false, wait: TimeInterval = 2.5, @ViewBuilder _ content: () -> V) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let root = content().environment(\.colorScheme, dark ? .dark : .light)
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = appearance
        var frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        hosting.frame = frame
        settle(wait)
        hosting.layoutSubtreeIfNeeded()
        if fit {
            let size = hosting.fittingSize
            if size.width > 0 && size.height > 0 {
                frame = NSRect(origin: .zero, size: size)
                window.setContentSize(size)
                hosting.frame = frame
                hosting.layoutSubtreeIfNeeded()
            }
        }
        settle(0.3)

        let pixelsWide = Int(frame.width * scale)
        let pixelsHigh = Int(frame.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            FileHandle.standardError.write("\(name): no bitmap\n".data(using: .utf8)!)
            return
        }
        rep.size = frame.size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        if isUniform(rep), let layer = hosting.layer,
           let context = NSGraphicsContext(bitmapImageRep: rep) {
            // Some layer-backed SwiftUI content does not draw through
            // cacheDisplay; render the layer tree instead.
            let cg = context.cgContext
            cg.scaleBy(x: scale, y: scale)
            layer.render(in: cg)
        }
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        let url = output.appendingPathComponent("\(name).png")
        do {
            try data.write(to: url)
            print("wrote \(url.path)\(isUniform(rep) ? " (blank)" : "")")
        } catch {
            FileHandle.standardError.write("\(name): \(error.localizedDescription)\n".data(using: .utf8)!)
        }
        window.contentView = nil
        window.close()
    }

    private func isUniform(_ rep: NSBitmapImageRep) -> Bool {
        guard let first = rep.colorAt(x: 0, y: 0) else { return true }
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 40)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 40)) {
                if rep.colorAt(x: x, y: y) != first { return false }
            }
        }
        return true
    }
}

@main
struct ImporterSnapshots {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count >= 4 else {
            print("usage: ImporterSnapshots <fixtures.json> <fonts directory> <output directory> [scale]")
            exit(2)
        }
        let fixtures = URL(fileURLWithPath: arguments[1])
        let fonts = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let output = URL(fileURLWithPath: arguments[3], isDirectory: true)
        let scale = arguments.count > 4 ? CGFloat(Double(arguments[4]) ?? 2) : 2

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let fontFiles = (try? FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil)) ?? []
        for file in fontFiles where file.pathExtension.lowercased() == "ttf" {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let helper: PreviewHelper
        do {
            helper = try PreviewHelper(fixtureURL: fixtures)
        } catch {
            print("The fixtures could not be loaded: \(error.localizedDescription)")
            exit(1)
        }
        let model = AppModel(helper: helper, preferences: SnapshotPreferences().value)
        let shot = Snapshotter(output: output, scale: scale)

        model.bootstrapIfNeeded()
        shot.settle(10) { model.currentBatchDetail != nil && !model.isBusy }
        guard model.currentBatchDetail != nil else {
            print("The preview run did not load.")
            exit(1)
        }

        let window = (width: CGFloat(1180), height: CGFloat(780))
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            shot.render("run-\(suffix)", width: window.width, height: window.height, dark: dark) {
                ContentView().environmentObject(model)
            }
        }
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            shot.render("diff\(suffix)", width: window.width, height: window.height, dark: dark) {
                ContentView(mode: .diff).environmentObject(model)
            }
            shot.render("json\(suffix)", width: window.width, height: window.height, dark: dark) {
                ContentView(mode: .json).environmentObject(model)
            }
        }
        shot.render("run-full", width: window.width, height: 2700, wait: 4) {
            ContentView().environmentObject(model)
        }
        shot.render("diff-full", width: window.width, height: 3600) {
            ContentView(mode: .diff).environmentObject(model)
        }
        shot.render("json-full", width: window.width, height: 3100) {
            ContentView(mode: .json).environmentObject(model)
        }
        shot.render("compact", width: 900, height: 620) {
            ContentView().environmentObject(model)
        }

        model.requestImportSheet()
        shot.settle(0.5)
        shot.render("import", width: window.width, height: window.height) {
            ContentView().environmentObject(model)
        }
        model.cancelImportSheet()

        for dark in [false, true] {
            shot.render("settings-\(dark ? "dark" : "light")", width: 560, height: 560, dark: dark, fit: true) {
                SettingsView().environmentObject(model)
            }
        }

        model.requestApply()
        shot.settle(5) { model.isShowingApplyConfirmation }
        for dark in [false, true] {
            shot.render("publish-\(dark ? "dark" : "light")", width: 540, height: 400, dark: dark, fit: true) {
                ApplyReviewSheet().environmentObject(model)
            }
        }
        model.isShowingApplyConfirmation = false
        model.currentApplyPreview = nil

        if let record = model.filteredCurrentRecords.first(where: { $0.is_update && model.canEdit($0) })
            ?? model.filteredCurrentRecords.first(where: { model.canEdit($0) }) {
            model.selectRecord(record)
            model.beginEditingSelectedRecord()
            shot.settle(0.5)
            for dark in [false, true] {
                shot.render("editor-\(dark ? "dark" : "light")", width: 640, height: 680, dark: dark, fit: true) {
                    RecordEditorSheet().environmentObject(model)
                }
            }
            model.cancelRecordEditing()
        }

        helper.selectQueueScenario(.emptyQueue)
        model.currentBatchID = nil
        model.currentBatchDetail = nil
        model.selectedRecordID = nil
        model.availableBatches = []
        model.refreshFromUI()
        shot.settle(5) { !model.isBusy }
        for dark in [false, true] {
            shot.render("empty-\(dark ? "dark" : "light")", width: window.width, height: window.height, dark: dark) {
                ContentView().environmentObject(model)
            }
        }
        exit(0)
    }
}
