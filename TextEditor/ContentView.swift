//
//  ContentView.swift
//  Text Editor
//
//  Created by Charlie Lockyer on 1/17/26.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Main document view that handles file opening, saving, editing, and markdown rendering.
/// Each window has its own instance with independent state.
struct DocumentWindow: View {
    @State private var text: String = ""
    @State private var fileURL: URL? = nil
    @State private var isDirty: Bool = false
    @State private var isEditing: Bool = false

    @State private var showOpenPanel: Bool = false
    @State private var showSavePanel: Bool = false

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isMarkdown: Bool {
        guard let ext = fileURL?.pathExtension.lowercased() else { return false }
        return ext == "md" || ext == "markdown"
    }

    private var windowTitle: String {
        let name = fileURL?.lastPathComponent ?? "Untitled"
        return isDirty ? "\(name) — Edited" : name
    }

    var body: some View {
        Group {
            if isEmpty && !isEditing && fileURL == nil {
                WelcomeView(onNewFile: {
                    isEditing = true
                }, onOpenFile: {
                    showOpenPanel = true
                })
            } else if !isEditing {
                MarkdownView(attributedString: MarkdownRenderer.render(text))
            } else {
                EditorView(text: $text)
                    .onChange(of: text) { _, _ in
                        isDirty = true
                    }
            }
        }
        .navigationTitle(windowTitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isEditing.toggle()
                } label: {
                    Label(
                        isEditing ? "View" : "Edit",
                        systemImage: isEditing ? "eye" : "pencil"
                    )
                }
            }
        }
        .onAppear {
            if !isMarkdown && !isEmpty {
                isEditing = true
            }
        }
        .fileImporter(
            isPresented: $showOpenPanel,
            allowedContentTypes: [.text, .plainText, .sourceCode],
            allowsMultipleSelection: false
        ) { result in
            handleOpenResult(result)
        }
        .fileExporter(
            isPresented: $showSavePanel,
            document: TextFileDocument(text: text),
            contentType: .plainText,
            defaultFilename: fileURL?.lastPathComponent ?? "Untitled.txt"
        ) { result in
            handleSaveResult(result)
        }
        // MARK: - Menu Command Handlers
        // NotificationCenter is used for file operations (broadcast is acceptable).
        // Each window responds to these and handles its own file.
        .onReceive(NotificationCenter.default.publisher(for: .openDocument)) { _ in
            showOpenPanel = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .saveDocument)) { _ in
            save()
        }
        .onReceive(NotificationCenter.default.publisher(for: .saveDocumentAs)) { _ in
            showSavePanel = true
        }
        // MARK: - Focused Values (Per-Window State)
        // Exposes this window's state to the focused value system.
        // When this window is focused, @FocusedBinding(\.isEditing) in TextEditorApp
        // will bind to THIS window's $isEditing, enabling per-window toggle.
        .focusedSceneValue(\.openDocument, OpenDocumentAction { showOpenPanel = true })
        .focusedSceneValue(\.isEditing, $isEditing)
    }

    private func handleOpenResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            openFile(at: url)
        case .failure(let error):
            print("Open failed: \(error)")
        }
    }

    private func openFile(at url: URL) {
        // IMPORTANT: Security-scoped resource access is REQUIRED for sandboxed apps.
        // Without this, you get NSCocoaErrorDomain Code=257 "permission denied".
        // See CLAUDE.md "Gotcha #1" for details.
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            text = content
            fileURL = url
            isDirty = false

            // UX decision: Markdown files open in view mode (to see rendered output),
            // all other files open in edit mode (plain text editing).
            let ext = url.pathExtension.lowercased()
            isEditing = !(ext == "md" || ext == "markdown")
        } catch {
            print("Failed to read file: \(error)")
        }
    }

    private func handleSaveResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            fileURL = url
            isDirty = false
        case .failure(let error):
            print("Save failed: \(error)")
        }
    }

    private func save() {
        if let url = fileURL {
            // Start accessing security-scoped resource
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            // Save to existing file
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                isDirty = false
            } catch {
                print("Save failed: \(error)")
                // Fall back to Save As
                showSavePanel = true
            }
        } else {
            // No file yet, show Save As
            showSavePanel = true
        }
    }
}

// MARK: - File Document Wrapper

/// Minimal FileDocument implementation for .fileExporter() compatibility.
/// We don't use DocumentGroup (see CLAUDE.md "Why We Abandoned DocumentGroup"),
/// but .fileExporter() requires a FileDocument type.
struct TextFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText, .text] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let string = String(data: data, encoding: .utf8) {
            text = string
        } else {
            text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = text.data(using: .utf8)!
        return FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Focused Value Keys

/// SwiftUI's FocusedValueKey system enables per-window state management.
/// Each window publishes its state via .focusedSceneValue(), and the app
/// can read/write the focused window's state via @FocusedValue/@FocusedBinding.
///
/// This is the correct pattern for per-window commands like Cmd+E (toggle edit).
/// NotificationCenter would broadcast to ALL windows - see CLAUDE.md "Gotcha #6".

/// Action wrapper for triggering the open file dialog on a specific window.
struct OpenDocumentAction {
    let action: () -> Void
    func callAsFunction() { action() }
}

/// FocusedValueKey for the open document action (read-only capability).
struct OpenDocumentKey: FocusedValueKey {
    typealias Value = OpenDocumentAction
}

/// FocusedValueKey for the editing state (read-write binding).
/// Using Binding<Bool> allows @FocusedBinding to modify the focused window's state.
struct IsEditingKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    var openDocument: OpenDocumentAction? {
        get { self[OpenDocumentKey.self] }
        set { self[OpenDocumentKey.self] = newValue }
    }

    var isEditing: Binding<Bool>? {
        get { self[IsEditingKey.self] }
        set { self[IsEditingKey.self] = newValue }
    }
}

struct WelcomeView: View {
    var onNewFile: () -> Void
    var onOpenFile: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            VStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 48))
                    .foregroundColor(.accentColor)

                Text("Text")
                    .font(.largeTitle)
                    .fontWeight(.semibold)

                Text("Lightweight Text & Markdown Editor")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            VStack(spacing: 12) {
                Button {
                    onNewFile()
                } label: {
                    Label("New File", systemImage: "doc.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    onOpenFile()
                } label: {
                    Label("Open File", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .frame(width: 180)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EditorView: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.visible)
    }
}

// MARK: - Markdown View

/// Wraps NSTextView to display rendered markdown as attributed text.
/// We use NSTextView instead of WKWebView because:
/// 1. WKWebView fails in sandboxed apps (WebKit process permission errors)
/// 2. NSAttributedString integrates with system colors for automatic dark mode
/// 3. Much lighter weight than a full web view
/// See CLAUDE.md "Markdown Rendering: Native NSAttributedString vs WKWebView".
struct MarkdownView: NSViewRepresentable {
    let attributedString: NSAttributedString

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 20, height: 20)
        textView.isAutomaticLinkDetectionEnabled = true

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let textView = scrollView.documentView as! NSTextView
        textView.textStorage?.setAttributedString(attributedString)
    }
}

#Preview {
    DocumentWindow()
}
