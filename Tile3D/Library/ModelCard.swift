import SwiftUI

/// A large picture with a name below it, for templates and library objects.
struct ModelCard<Content: View>: View {
    let title: Text
    var shape: CGFloat = 1
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 9) {
            Backdrop()
                .overlay { content }
                .aspectRatio(shape, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.06)) }
            title.font(.subheadline).lineLimit(1).foregroundStyle(.primary)
        }
        .contentShape(.rect(cornerRadius: 22))
    }
}

/// The sky that models float in, on cards and on the start screen.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(colors: Self.colors(scheme), startPoint: .top, endPoint: .bottom)
    }

    static func colors(_ scheme: ColorScheme) -> [Color] {
        scheme == .dark
            ? [Color(red: 0.16, green: 0.19, blue: 0.33), Color(red: 0.09, green: 0.10, blue: 0.19)]
            : [Color(red: 0.74, green: 0.87, blue: 0.97), Color(red: 0.93, green: 0.96, blue: 0.98)]
    }
}

/// A picture of a model that appears as soon as it is drawn.
struct ModelPictureView: View {
    let key: String
    let project: () -> Project?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: key) {
            let next = await ModelPicture.image(key, project: project)
            withAnimation(.easeOut(duration: 0.2)) { image = next }
        }
        .accessibilityHidden(true)
    }
}

/// Lets a card sink in a little under the finger.
struct CardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
            .hoverEffect(.lift)
    }
}
