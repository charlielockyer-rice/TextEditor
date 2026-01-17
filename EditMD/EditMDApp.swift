//
//  EditMDApp.swift
//  EditMD
//
//  Created by Charlie Lockyer on 1/17/26.
//

import SwiftUI

@main
struct EditMDApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: EditMDDocument()) { file in
            ContentView(document: file.$document)
        }
    }
}
