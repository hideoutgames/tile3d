import SwiftUI
import simd

/// Shows how high the drawing plane is and moves it. Floats on the plane, next to the model.
struct PlaneHandle: View {
    let editor: Editor
    let modeling: ModelingController
    @State private var drag: (origin: SIMD3<Float>, anchor: SIMD3<Float>, start: CGPoint)?

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            if let place = modeling.planeHandlePlace(editor.camera, in: frame) {
                Label {
                    Text(modeling.planeHeight).monospacedDigit()
                } icon: {
                    Image(systemName: "arrow.left.and.right")
                        .foregroundStyle(place.color)
                        .rotationEffect(place.angle)
                }
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 13)
                .frame(minWidth: 62, minHeight: 40)
                .contentShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
                .hoverEffect(.lift)
                .contextMenu { Button("Reset Grid", systemImage: "arrow.counterclockwise") { modeling.resetPlane() } }
                .position(x: place.point.x - frame.minX, y: place.point.y - frame.minY)
                .gesture(moving)
                .accessibilityLabel("Grid Height")
                .accessibilityValue(modeling.planeHeight)
                .accessibilityAdjustableAction { modeling.stepPlane($0 == .increment ? 1 : -1) }
            }
        }
    }

    private var moving: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if drag == nil, let anchor = modeling.planePoint(at: value.startLocation, editor.camera) {
                    drag = (modeling.plane.origin, anchor, value.startLocation)
                }
                if let drag { modeling.movePlane(from: drag.origin, anchor: drag.anchor, drag.start, to: value.location, editor.camera) }
            }
            .onEnded { _ in drag = nil }
    }
}

extension ModelingController {
    /// Where the handle floats: at the corner of the model that is lowest on the screen, clear of the tools.
    func planeHandlePlace(_ camera: OrbitCamera, in frame: CGRect) -> (point: CGPoint, angle: Angle, color: Color)? {
        guard tool.usesPlane, settings.showsGrid, plane.orientation != .surface, case .none = stroke else { return nil }
        let normal = plane.normal, axes = plane.axes(facing: camera), length = tileLength, size = canvasSize
        // Seen from straight above, there is no way to drag it up or down.
        guard abs(dot(normal, camera.directionToViewer(from: plane.origin))) < 0.97 else { return nil }
        let bounds = editor.project.bounds ?? (SIMD3(repeating: -length), SIMD3(repeating: length))
        let middle = (bounds.min + bounds.max) / 2, extent = (bounds.max - bounds.min) / 2
        let across = axes.right * (abs(dot(extent, axes.right)) + length), upward = axes.up * (abs(dot(extent, axes.up)) + length)
        let corners = [-across - upward, across - upward, across + upward, -across + upward].compactMap { corner -> CGPoint? in
            let place = middle + corner
            return camera.project(place - normal * dot(place - plane.origin, normal), in: size)
        }
        guard let corner = corners.max(by: { $0.y - $0.x * 0.35 < $1.y - $1.x * 0.35 }) else { return nil }
        let safe = frame.insetBy(dx: 100, dy: 40)
        let point = CGPoint(x: min(max(corner.x, safe.minX), safe.maxX), y: min(max(corner.y, safe.minY), safe.maxY - 50))
        guard let anchor = planePoint(at: point, camera),
              let ahead = camera.project(anchor + normal * 40 * camera.unitsPerPoint(at: anchor, in: size), in: size) else { return nil }
        let size3 = simd_abs(normal)
        let color: Color = size3.y > 0.9 ? .green : size3.x > 0.9 ? .red : .blue
        return (point, .radians(atan2(ahead.y - point.y, ahead.x - point.x)), color)
    }

    /// How far the plane is from the middle of the world, in tiles.
    var planeHeight: String {
        let height = Double((plane.height ?? 0) / tileLength)
        return (abs(height) < 0.005 ? 0 : height).formatted(.number.precision(.fractionLength(0...2)))
    }

    func planePoint(at location: CGPoint, _ camera: OrbitCamera) -> SIMD3<Float>? { plane.hit(camera.ray(through: location, in: canvasSize)) }

    func movePlane(from origin: SIMD3<Float>, anchor: SIMD3<Float>, _ start: CGPoint, to end: CGPoint, _ camera: OrbitCamera) {
        let normal = plane.normal
        guard let a = camera.ray(through: start, in: canvasSize).parameter(alongAxis: normal, through: anchor),
              let b = camera.ray(through: end, in: canvasSize).parameter(alongAxis: normal, through: anchor) else { return }
        let step = placingStep
        plane.origin = origin + normal * (step > 0 ? ((b - a) / step).rounded() * step : b - a)
    }

    func stepPlane(_ steps: Float) { plane.origin += plane.normal * steps * max(placingStep, 1 / Float(editor.project.pixelsPerUnit)) }
}
