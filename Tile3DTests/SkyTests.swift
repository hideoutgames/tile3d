import SwiftUI
import Testing
import UIKit
@testable import Tile3D

/// The sky behind the main menu is only a decoration, so it must never get in the way of a finger.
@MainActor
struct SkyTests {
    private let clouds = HomeLayout(size: CGSize(width: 1180, height: 820), bar: 74).clouds(isEmpty: false)

    private func sky(_ scroll: SkyScroll? = nil, isDark: Bool = false, isMoving: Bool, in window: UIWindow? = nil) -> SkyLayersView {
        let sky = SkyLayersView(scroll ?? SkyScroll())
        sky.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        window?.addSubview(sky)
        sky.show(clouds, isDark: isDark, isMoving: isMoving)
        sky.layoutIfNeeded()
        return sky
    }

    private func pictures(_ sky: SkyLayersView) -> [CALayer] { (sky.layer.sublayers ?? []).filter { $0.contents != nil } }

    @Test(arguments: SkyCloud.Picture.allCases) func everyCloudHasALookForTheNight(_ cloud: SkyCloud.Picture) throws {
        let looks = try [UIUserInterfaceStyle.light, .dark].map { style in
            let image = try #require(UIImage(named: cloud.rawValue, in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: style)))
            let data = try #require(image.pngData())
            return try #require(PixelImage(data: data))
        }
        #expect(looks[0].width == looks[1].width && looks[0].pixels != looks[1].pixels)
        for look in looks { #expect(look.width > look.height && look[0, 0].a == 0 && look[look.width / 2, look.height / 2].a == 255) }
    }

    @Test func nothingMovesWhileNobodyLooks() throws {
        let window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first), sky = sky(isDark: true, isMoving: true, in: window)
        defer { sky.removeFromSuperview() }
        #expect(pictures(sky).count == clouds.count && pictures(sky).allSatisfy { $0.animation(forKey: "drift") != nil })
        let places = pictures(sky).map(\.position)
        sky.show(clouds, isDark: true, isMoving: false)
        #expect(pictures(sky).allSatisfy { $0.animationKeys() == nil })
        // They stay where they are.
        for (layer, place) in zip(pictures(sky), places) { #expect(abs(layer.position.x - place.x) < 2) }
    }

    /// Nobody must notice that the other tab has a sky of its own.
    @Test func bothTabsShowTheSameSky() {
        let first = sky(isMoving: true), second = sky(isMoving: true)
        #expect(pictures(first).count == clouds.count)
        for (a, b) in zip(pictures(first), pictures(second)) { #expect(abs(a.position.x - b.position.x) < 1 && a.position.y == b.position.y) }
    }

    @Test func cloudsFollowTheCardsALittle() {
        let scroll = SkyScroll(), sky = sky(scroll, isMoving: false), before = pictures(sky).map(\.frame.minY)
        scroll.offset = 100
        for (index, layer) in pictures(sky).enumerated() {
            let moved = before[index] - layer.frame.minY
            #expect(moved > 10 && moved < 60 && abs(moved - 100 * clouds[index].pull) < 0.01)
        }
    }

    /// While something moves behind the cards, the system puts them together again for every image. A mask, round corners that cut something off
    /// or a shadow of unknown shape would take a pass of its own every time.
    @Test func cardsNeedNoExtraPass() async throws {
        let window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first), before = window.rootViewController
        defer { window.rootViewController = before }
        let picture = UIImage(cgImage: PixelImage(width: 512, height: 512, fill: RGBA(r: 200, g: 90, b: 40, a: 255)).cgImage)
        let host = UIHostingController(rootView: SkyCard(radius: 26) { Image(uiImage: picture).resizable().padding(8) }.frame(width: 260, height: 200))
        window.rootViewController = host
        try await Task.sleep(for: .milliseconds(300))
        var shadows = 0
        func check(_ layer: CALayer) {
            #expect(layer.mask == nil && !layer.shouldRasterize && layer.compositingFilter == nil && layer.filters?.isEmpty ?? true)
            #expect(!layer.masksToBounds || layer.cornerRadius == 0)
            // The shadow belongs to the pane alone. Nothing lies on the layer that casts it.
            if layer.shadowOpacity > 0 {
                shadows += 1
                #expect(layer.shadowPath != nil || layer.sublayers?.contains { $0.contents != nil } != true)
            }
            layer.sublayers?.forEach(check)
        }
        check(host.view.layer)
        #expect(shadows == 1, "\(host.traitCollection.userInterfaceStyle.rawValue)")
    }
}
