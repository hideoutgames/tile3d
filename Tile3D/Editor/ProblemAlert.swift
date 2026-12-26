import SwiftUI

extension View {
    /// Tells what did not work out, until people have read it.
    func tells(_ problem: Binding<Editor.Problem?>) -> some View {
        alertInTurn(
            Text(problem.wrappedValue?.title ?? ""), isPresented: Binding { problem.wrappedValue != nil } set: { if !$0 { problem.wrappedValue = nil } },
            presenting: problem.wrappedValue
        ) { _ in } message: { Text($0.message) }
    }
}
