import SwiftUI

/// A large picture with a name below it, for templates.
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
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Backdrop.edge) }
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

    /// The line around a card. Styles such as `.primary` change on glass, and turn black when a menu lifts the card.
    static let edge = Color(uiColor: .label).opacity(0.06)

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
                    .padding(2)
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

/// Stands for a project that nobody has built anything in yet.
struct EmptyFloor: View {
    var body: some View {
        Canvas { context, size in
            let unit = min(size.width / 8, size.height / 5), middle = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ x: Double, _ z: Double) -> CGPoint {
                CGPoint(x: middle.x + (x - z) * 0.866 * unit, y: middle.y + (x + z) * 0.5 * unit)
            }
            var lines = Path()
            for step in 0...4 {
                let a = Double(step) - 2
                lines.addLines([point(a, -2), point(a, 2)])
                lines.addLines([point(-2, a), point(2, a)])
            }
            context.stroke(lines, with: .style(.tertiary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}
