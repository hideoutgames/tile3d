import SwiftUI
import Testing
import UIKit
@testable import Tile3D

/// The sky behind the main menu is only a decoration, so it must never get in the way of a finger.
@MainActor
struct SkyTests {
    private func sky(_ scroll: SkyScroll? = nil, isMoving: Bool, in window: UIWindow? = nil) -> StarsView {
        let sky = StarsView(scroll ?? SkyScroll())
        sky.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        window?.addSubview(sky)
        sky.isMoving = isMoving
        sky.layoutIfNeeded()
        return sky
    }

    private func stars(_ sky: StarsView) -> [CALayer] { sky.layer.sublayers?.first?.sublayers ?? [] }

    @Test func nothingMovesWhileNobodyLooks() throws {
        let window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first), sky = sky(isMoving: true, in: window)
        defer { sky.removeFromSuperview() }
        #expect(stars(sky).count > 50 && stars(sky).allSatisfy { $0.animation(forKey: "twinkle") != nil })
        sky.isMoving = false
        #expect(stars(sky).allSatisfy { $0.animationKeys() == nil })
    }

    /// Nobody must notice that the other tab has a sky of its own.
    @Test func bothTabsShowTheSameSky() {
        let first = sky(isMoving: true), second = sky(isMoving: true)
        for (a, b) in zip(stars(first), stars(second)) { #expect(a.position == b.position && a.bounds == b.bounds && a.opacity == b.opacity) }
    }

    @Test func starsFollowTheCardsALittle() throws {
        let scroll = SkyScroll(), sky = sky(scroll, isMoving: false), layer = try #require(sky.layer.sublayers?.first)
        scroll.offset = 100
        #expect(abs(layer.affineTransform().ty + 12) < 0.01)
        // Even at the end of a long list, the sky is full of them.
        scroll.offset = 9000
        #expect(abs(layer.affineTransform().ty) < 100)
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
        #expect(shadows > 0)
    }
}
