import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import LoomSignalBridge

final class PortableLayerPlacesTests: XCTestCase {
    private final class Picture: LoomLayerProvider {
        let nativeContent: LoomHostLayer
        init(_ layer: SimpleLayer) { nativeContent = layer }
        func attached(to host: LoomHost?) {}
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
    }

    private func view(showing layer: SimpleLayer) -> LoomView {
        let media = Node(kind: .media, props: [Prop(.image, .constant(.string("sticker"))), Prop(.width, .constant(.double(40))), Prop(.height, .constant(.double(40)))])
        return LoomView(document: Document(nodes: [media]), frame: CGRect(x: 10, y: 20, width: 40, height: 40), layers: { _ in Picture(layer) }, trust: .app)
    }

    func testTheFrameOfALayerOnTheScreenCountsItsViewAndItsWindow() throws {
        let layer = SimpleLayer(), sticker = SimpleLayer(frame: CGRect(x: 4, y: 6, width: 30, height: 20))
        layer.addSublayer(sticker)
        let view = view(showing: layer), window = PortableWindow(size: CGSize(width: 200, height: 100))
        XCTAssertNil(PortableHosts().frameOnScreen(sticker, in: view))
        window.setFrame(CGRect(x: 300, y: 400, width: 200, height: 100), display: false)
        window.show(view)
        view.frame = CGRect(x: 10, y: 20, width: 40, height: 40)
        view.updateNow()
        XCTAssertEqual(PortableHosts().frameOnScreen(sticker, in: view), CGRect(x: 314, y: 426, width: 30, height: 20))
        XCTAssertNil(PortableHosts().frameOnScreen(SimpleLayer(), in: view))
    }

    func testAMountedLayerFillsItsSlotAndKeepsItsSize() {
        let slot = SimpleLayer(frame: CGRect(x: 50, y: 60, width: 80, height: 40)), layer = SimpleLayer(frame: CGRect(x: 7, y: 9, width: 20, height: 10))
        let container = layer.mountFilling(slot)
        XCTAssertTrue(container.superlayer === slot)
        XCTAssertTrue(layer.superlayer === container)
        XCTAssertEqual(container.frame, CGRect(x: 0, y: 0, width: 80, height: 40))
        XCTAssertEqual(layer.bounds.size, CGSize(width: 20, height: 10))
        XCTAssertEqual(layer.position, CGPoint(x: 40, y: 20))
        XCTAssertEqual(layer.affineTransform, LoomTransform(scaleX: 4, y: 4))
    }

    func testAPopupShowsItsPanelInTheWholeWindow() {
        let popup = PortableHosts().popupWindow(CGRect(x: 0, y: 0, width: 160, height: 120))
        let content = LoomHostView(frame: CGRect(x: 0, y: 0, width: 140, height: 100))
        let panel = LoomMenuPanel(content: content, backdrop: .veil, fill: .clear, cornerRadius: 8)
        popup.fill(with: panel, named: "picker")
        XCTAssertEqual((popup as? PortableWindow)?.name, "picker")
        XCTAssertEqual(panel.frame, CGRect(x: 0, y: 0, width: 160, height: 120))
        XCTAssertTrue(panel.superview === popup.contentHost as AnyObject?)
    }
}
