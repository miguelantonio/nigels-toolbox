import SwiftUI
import UIKit
import Photos
import UniformTypeIdentifiers

/// Inspector sheet for reviewing generated `.txt`, searchable `.pdf`, redlined `.docx`, or scrubbed media outputs,
/// including color-coded legal blackline rendering, native QuickLook preview, Photos library saving, and multi-app sharing.
public struct OutputResultSheet: View {
    @Environment(\.dismiss) private var dismiss
    public let artifact: ToolOutputArtifact
    public let accentColor: Color

    @State private var searchText: String = ""
    @State private var inspectorTab: InspectorTab = .primaryView
    @State private var showOnlyChangedClauses: Bool = false
    @State private var copiedConfirmation: Bool = false
    @State private var savedToPhotosMessage: String?
    @State private var showingShareSheet: Bool = false
    @State private var showingFileExporter: Bool = false

    private enum InspectorTab: String, CaseIterable {
        case primaryView = "Primary View"
        case secondaryView = "Document / Text"
    }

    public init(artifact: ToolOutputArtifact, accentColor: Color) {
        self.artifact = artifact
        self.accentColor = accentColor
    }

    private var isPDF: Bool {
        artifact.utType.conforms(to: .pdf)
    }

    private var isRedlineDOCX: Bool {
        artifact.redlinePreview != nil
    }

    private var isCleanedMediaBatch: Bool {
        let ext = artifact.fileURL.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "heic", "mov", "mp4", "m4v"].contains(ext)
    }

    private var filteredPlainText: String {
        let raw = artifact.previewText ?? ""
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return raw }

        let matchingLines = raw
            .components(separatedBy: .newlines)
            .filter { $0.localizedCaseInsensitiveContains(trimmed) }
        return matchingLines.isEmpty
            ? "No lines matching \"\(trimmed)\"."
            : matchingLines.joined(separator: "\n\n")
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                metricsHeaderBar

                if isPDF || isRedlineDOCX || isCleanedMediaBatch {
                    Picker("View Mode", selection: $inspectorTab) {
                        Text(primaryTabTitle).tag(InspectorTab.primaryView)
                        Text(secondaryTabTitle).tag(InspectorTab.secondaryView)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                contentPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let savedToPhotosMessage {
                    Text(savedToPhotosMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.vertical, 6)
                }

                bottomExportActionRow
            }
            .navigationTitle(artifact.filename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showingShareSheet) {
                ActivityShareSheet(activityItems: artifact.allFileURLs)
            }
            .fileExporter(
                isPresented: $showingFileExporter,
                document: ArtifactExportDocument(fileURL: artifact.fileURL),
                contentType: artifact.utType,
                defaultFilename: artifact.fileURL.lastPathComponent
            ) { _ in }
        }
    }

    private var primaryTabTitle: String {
        if isRedlineDOCX { return "Visual Redline" }
        if isPDF { return "PDF Preview" }
        if isCleanedMediaBatch { return "Audit Report" }
        return "Preview"
    }

    private var secondaryTabTitle: String {
        if isRedlineDOCX { return ".DOCX QuickLook" }
        if isPDF { return "OCR Text" }
        if isCleanedMediaBatch { return "Media QuickLook" }
        return "Raw Text"
    }

    @ViewBuilder
    private var contentPane: some View {
        if isRedlineDOCX, let paragraphs = artifact.redlinePreview {
            if inspectorTab == .primaryView {
                visualContractRedlinePane(paragraphs: paragraphs)
            } else {
                QuickLookPreviewView(urls: [artifact.fileURL])
            }
        } else if isPDF {
            if inspectorTab == .primaryView {
                PDFKitRepresentedView(url: artifact.fileURL)
            } else {
                textPreviewPane
            }
        } else if isCleanedMediaBatch {
            if inspectorTab == .primaryView {
                textPreviewPane
            } else {
                QuickLookPreviewView(urls: artifact.allFileURLs)
            }
        } else {
            textPreviewPane
        }
    }

    // MARK: - Rich Color-Coded Contract Redline Inspector

    private func visualContractRedlinePane(paragraphs: [RedlineParagraphPreview]) -> some View {
        let visible = showOnlyChangedClauses ? paragraphs.filter(\.hasChanges) : paragraphs

        return VStack(spacing: 0) {
            HStack {
                HStack(spacing: 10) {
                    Text("Inserted")
                        .font(.caption2.weight(.bold))
                        .underline()
                        .foregroundStyle(.blue)
                    Text("Deleted")
                        .font(.caption2.weight(.semibold))
                        .strikethrough()
                        .foregroundStyle(.red)
                }
                Spacer()
                Toggle("Changed Clauses Only", isOn: $showOnlyChangedClauses)
                    .labelsHidden()
                Text("Changed Only")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemGroupedBackground))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if visible.isEmpty {
                        Text("No differences found between Baseline and Revised documents.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
                    } else {
                        ForEach(visible) { para in
                            Text(styledRedlineAttributedString(para))
                                .font(.system(size: 14))
                                .textSelection(.enabled)
                                .padding(.leading, para.hasChanges ? 10 : 0)
                                .overlay(alignment: .leading) {
                                    if para.hasChanges {
                                        Rectangle()
                                            .fill(Color.blue)
                                            .frame(width: 3)
                                    }
                                }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func styledRedlineAttributedString(_ paragraph: RedlineParagraphPreview) -> AttributedString {
        var result = AttributedString()
        for span in paragraph.spans {
            var part = AttributedString(span.text)
            switch span.kind {
            case .equal:
                part.foregroundColor = UIColor.label
            case .deleted:
                part.foregroundColor = UIColor.systemRed
                part.strikethroughStyle = .single
                part.strikethroughColor = UIColor.systemRed
            case .inserted:
                part.foregroundColor = UIColor.systemBlue
                part.underlineStyle = .single
                part.underlineColor = UIColor.systemBlue
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(part)
        }
        return result
    }

    private var metricsHeaderBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                metricPill(label: "Size", value: artifact.formattedFileSize)
                ForEach(artifact.metrics) { metric in
                    metricPill(label: metric.label, value: metric.value)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(.secondarySystemGroupedBackground))
    }

    private func metricPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var textPreviewPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter lines…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            ScrollView {
                Text(filteredPlainText.isEmpty ? "[Empty text output]" : filteredPlainText)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    private var bottomExportActionRow: some View {
        HStack(spacing: 10) {
            if isCleanedMediaBatch {
                Button {
                    Task { await saveCleanedMediaToPhotosLibrary() }
                } label: {
                    Label("Save to Photos", systemImage: "photo.badge.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else if let text = artifact.previewText, !text.isEmpty {
                Button {
                    UIPasteboard.general.string = text
                    copiedConfirmation = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copiedConfirmation = false
                    }
                } label: {
                    Label(copiedConfirmation ? "Copied" : "Copy Text", systemImage: copiedConfirmation ? "checkmark" : "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if artifact.additionalFileURLs.isEmpty {
                Button {
                    showingFileExporter = true
                } label: {
                    Label("Save to Files", systemImage: "folder.badge.plus")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            Button {
                showingShareSheet = true
            } label: {
                Label("Send to App", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(accentColor)
        }
        .padding(14)
        .background(.ultraThinMaterial)
    }

    // MARK: - Save Cleaned Media Directly to iOS Photos Library

    private func saveCleanedMediaToPhotosLibrary() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            savedToPhotosMessage = "Enable Photos Add-Only access in Settings to save directly to Camera Roll."
            return
        }

        let urls = artifact.allFileURLs
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in urls {
                    let ext = url.pathExtension.lowercased()
                    if ["mov", "mp4", "m4v"].contains(ext) {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    } else {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                    }
                }
            }
            savedToPhotosMessage = "Saved \(urls.count) sanitized file(s) to Photos."
        } catch {
            savedToPhotosMessage = "Could not save to Photos: \(error.localizedDescription)"
        }
    }
}
