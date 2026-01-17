//
//  ContentView.swift
//  EditMD
//
//  Created by Charlie Lockyer on 1/17/26.
//

import SwiftUI

struct ContentView: View {
    @Binding var document: EditMDDocument

    var body: some View {
        TextEditor(text: $document.text)
    }
}

#Preview {
    ContentView(document: .constant(EditMDDocument()))
}
