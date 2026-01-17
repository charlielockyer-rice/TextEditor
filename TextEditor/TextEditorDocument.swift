//
//  TextEditorDocument.swift
//  Text Editor
//
//  Created by Charlie Lockyer on 1/17/26.
//

import SwiftUI
import UniformTypeIdentifiers

struct TextEditorDocument: FileDocument {
    var text: String
    var fileExtension: String?

    var isMarkdown: Bool {
        guard let ext = fileExtension?.lowercased() else { return false }
        return ext == "md" || ext == "markdown"
    }

    init(text: String = "") {
        self.text = text
        self.fileExtension = nil
    }

    static var readableContentTypes: [UTType] {
        [
            .plainText,
            .text,
            .sourceCode,
            UTType(filenameExtension: "md") ?? .plainText,
            UTType(filenameExtension: "markdown") ?? .plainText,
            UTType(filenameExtension: "env") ?? .plainText,
            UTType(filenameExtension: "txt") ?? .plainText,
            UTType(filenameExtension: "json") ?? .plainText,
            UTType(filenameExtension: "yaml") ?? .plainText,
            UTType(filenameExtension: "yml") ?? .plainText,
            UTType(filenameExtension: "toml") ?? .plainText,
            UTType(filenameExtension: "cfg") ?? .plainText,
            UTType(filenameExtension: "conf") ?? .plainText,
            UTType(filenameExtension: "ini") ?? .plainText,
            UTType(filenameExtension: "log") ?? .plainText,
            UTType(filenameExtension: "sh") ?? .plainText,
            UTType(filenameExtension: "zsh") ?? .plainText,
            UTType(filenameExtension: "bash") ?? .plainText,
            UTType(filenameExtension: "fish") ?? .plainText,
        ]
    }

    static var writableContentTypes: [UTType] {
        readableContentTypes
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let string = String(data: data, encoding: .utf8)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = string
        fileExtension = configuration.contentType.preferredFilenameExtension
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = text.data(using: .utf8)!
        return .init(regularFileWithContents: data)
    }
}
