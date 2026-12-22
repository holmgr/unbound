import SwiftUI

struct WelcomeView: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 104, height: 104)
                .accessibilityHidden(true)
            Text("Unbound")
                .font(.system(size: 36, weight: .semibold, design: .serif))
                .accessibilityIdentifier("welcome.title")
                .accessibilityAddTraits(.isHeader)
            Text("PDFs, made for reading.")
                .font(.title3)
                .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.8))
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
