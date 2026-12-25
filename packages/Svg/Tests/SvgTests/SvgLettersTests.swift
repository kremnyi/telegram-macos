#if !os(macOS)
import Foundation
@testable import Svg
import XCTest

final class SvgLettersTests: XCTestCase {
    private struct BlockFont: SvgFont {
        let ascent: Float = 1, descent: Float = 0.5, xHeight: Float = 0.5
        var isItalic = false, height: Float = 1, letters = "abcdefAV\u{E9} \u{A0}"

        func glyph(for scalar: Unicode.Scalar) -> Int? { letters.unicodeScalars.contains(scalar) ? Int(scalar.value) : nil }
        func advance(of _: Int) -> Float { 1 }
        func kerning(_ first: Int, _ second: Int) -> Float { first == 65 && second == 86 ? -1 : 0 }
        func outline(of glyph: Int) -> [[SIMD2<Float>]] {
            let corners = [SIMD2<Float>(0, 0), SIMD2(0, height), SIMD2(1, height), SIMD2(1, 0), SIMD2(0, 0)]
            return glyph == 32 || glyph == 160 ? [] : [[corners[0]] + zip(corners, corners.dropFirst()).flatMap { [$0, $1, $1] }]
        }
    }

    private static let names = ["00000000": ".", "ff0000ff": "R", "00ff00ff": "G", "0000ffff": "B", "000000ff": "K", "ffffffff": "W", "80000080": "r"]

    private func picture(_ body: String, _ frame: String = "viewBox=\"0 0 8 4\" font-size=\"1\"", fonts: @escaping SvgFonts = { _ in [BlockFont()] }) -> SvgColorPicture? {
        SvgColorPicture(Data("<svg xmlns=\"http://www.w3.org/2000/svg\" \(frame)>\(body)</svg>".utf8), fonts: fonts)
    }

    private func rows(_ picture: SvgColorPicture?) throws -> [String] {
        let image = try XCTUnwrap(picture?.image(scale: 1))
        return (0 ..< image.height).map { row in
            (0 ..< image.width).map { column in
                let start = row * image.bytesPerRow + column * 4, color = [2, 1, 0, 3].map { String(Int(image.pixels[start + $0]) + 256, radix: 16).dropFirst() }.joined()
                return Self.names[color] ?? "<\(color)>"
            }.joined()
        }
    }

    private func check(_ body: String, _ expected: [String], line: UInt = #line) throws { XCTAssertEqual(try rows(picture(body)), expected, body, line: line) }

    private func check(_ body: String, _ row: String, line: UInt = #line) throws { try check(body, [row] + [String](repeating: "........", count: 3), line: line) }

    func testLettersHaveExactPlaces() throws {
        try check(##"<text x="1" y="2">aa a</text>"##, ["........", ".KK.K...", "........", "........"])
        try check(##"<text x="1 4" y="1 2 3" fill="red">abc</text>"##, [".R......", "....R...", ".....R..", "........"])
        try check(##"<text x="10%" dx=".2 1" y="1" dy="0 1 -1em">abc</text>"##, [".K..K...", "...K....", "........", "........"])
        try check(##"<text x="0 1 2 3" y="1">a<tspan x="5" fill="red">bc</tspan>d</text>"##, "K.RK.R..")
        try check(##"<text y="1">a<tspan x="0" dy="1">b</tspan><tspan x="0" dy="1">c</tspan></text>"##, ["K.......", "K.......", "K.......", "........"])
        try check(##"<text x="4" y="1" text-anchor="middle">ab</text><text x="8" y="2" text-anchor="end">abc</text><text x="8" y="3" direction="rtl">a</text>"##, ["...KK...", ".....KKK", ".......K", "........"])
        try check(##"<text text-anchor="middle"><tspan x="1" y="1">ab</tspan><tspan x="6" y="2">cd</tspan></text>"##, ["KK......", ".....KK.", "........", "........"])
        try check(##"<text x="2" y="1" rotate="0 90">ab</text>"##, ["..K.....", "...K....", "........", "........"])
        try check(##"<g transform="translate(1 2) scale(2)"><text font-size=".5">a</text></g><text transform="matrix(2 0 0 1 4 1)">b</text>"##, ["....KK..", ".K......", "........", "........"])
    }

    func testSpacesLengthsAndKerning() throws {
        try check("<text y=\"1\">\n  a \t <tspan fill=\"red\"> b\n</tspan>  c </text>", "K.R.K...")
        try check("<text y=\"1\" xml:space=\"preserve\"> a\n b</text><text y=\"2\" style=\"white-space:pre\">  a</text>", [".K..K...", "..K.....", "........", "........"])
        try check(##"<text y="1">a&#160; b&#xAD;c</text>"##, "K..KK...")
        try check(##"<text y="1" letter-spacing="1">ab</text><text y="2" word-spacing="2">a b</text><text y="3" text-anchor="end" x="8" letter-spacing="1">ab</text>"##, ["K.K.....", "K...K...", "....K.K.", "........"])
        try check(##"<text y="1" textLength="7">abc</text><text y="2" textLength="6" lengthAdjust="spacingAndGlyphs">abc</text><text y="3" x="8" text-anchor="end" textLength="5">ab</text>"##, ["K..K..K.", "KKKKKK..", "...K...K", "........"])
        try check(##"<text y="1">bAV<tspan fill="red">AV</tspan></text>"##, "KK<800000ff>.....".replacingOccurrences(of: "<800000ff>", with: "R"))
        try check(##"<text y="1">ae&#x301;b</text>"##, "KKK.....")
    }

    func testBaselines() throws {
        for (name, value, top) in [("dominant-baseline", "auto", 4), ("dominant-baseline", "middle", 5), ("dominant-baseline", "central", 5), ("dominant-baseline", "mathematical", 6), ("dominant-baseline", "text-before-edge", 8), ("dominant-baseline", "ideographic", 2),
                                   ("alignment-baseline", "before-edge", 8), ("alignment-baseline", "after-edge", 2), ("alignment-baseline", "baseline", 4), ("baseline-shift", "super", 1), ("baseline-shift", "sub", 7), ("baseline-shift", "25%", 3), ("baseline-shift", "-.5em", 6), ("baseline-shift", "2", 2)] {
            for text in ["<text y=\"8\" \(name)=\"\(value)\">a</text>", "<text y=\"8\"><tspan \(name)=\"\(value)\">a</tspan></text>"] {
                XCTAssertEqual(try rows(picture(text, "viewBox=\"0 0 4 12\" font-size=\"4\"")).firstIndex(of: "KKKK"), top, text)
            }
        }
        XCTAssertEqual(try rows(picture("<text y=\"8\" baseline-shift=\"1\"><tspan baseline-shift=\"1\">a</tspan></text>", "viewBox=\"0 0 4 12\" font-size=\"4\"")).firstIndex(of: "KKKK"), 2)
    }

    func testPaintsClipsAndOpacity() throws {
        try check(##"<g fill="red"><text y="1">a<a><tspan style="fill:blue">b</tspan></a><tspan visibility="hidden">c</tspan>d<tspan display="none">e</tspan>f</text></g>"##, "RB.RR...")
        try check(##"<text x="1" y="3" font-size="2" fill="none" stroke="blue" stroke-width="2">a</text>"##, ["BBBB....", "BBBB....", "BBBB....", "BBBB...."])
        try check(##"<text y="1" opacity=".5" fill="red" stroke="red" stroke-width="0">ab</text><text y="2" fill="red" opacity=".5">a<tspan x="0">b</tspan></text>"##, ["rr......", "r.......", "........", "........"])
        try check(##"<linearGradient id="g"><stop offset=".5" stop-color="red"/><stop offset=".5" stop-color="blue"/></linearGradient><text y="1" fill="url(#g)">ab<tspan>cd</tspan></text>"##, "RRBB....")
        try check(##"<clipPath id="c"><text x="1" y="2" fill="none">a b</text></clipPath><rect width="8" height="4" fill="red" clip-path="url(#c)"/>"##, ["........", ".R.R....", "........", "........"])
        try check(##"<mask id="m"><text x="1" y="2" fill="#fff">a b</text></mask><rect width="8" height="4" fill="red" mask="url(#m)"/>"##, ["........", ".R.R....", "........", "........"])
        try check(##"<defs><text id="t" y="1">a</text></defs><use href="#t"/><use href="#t" x="2" y="1" fill="red"/><switch><foreignObject><p>no</p></foreignObject><text x="4" y="1">b</text></switch>"##, ["K...K...", "..R.....", "........", "........"])
        let size = try XCTUnwrap(picture("<text x=\"2\" y=\"3\">abc</text>", "font-size=\"2\"")).size
        XCTAssertEqual([size.width, size.height], [6, 3])
    }

    func testFontsAreChosenByNameWeightAndSlant() throws {
        var styles: [SvgFontStyle] = []
        for (attributes, expected) in [("", SvgFontStyle(.serif)), ("font-family=\"Arial\"", SvgFontStyle(.sans)), ("font-family=\"Unknown\"", SvgFontStyle(.sans)), ("font-family=\"Times,serif\"", SvgFontStyle(.serif)),
                                       ("font-family=\"'Trebuchet MS', sans-serif\"", SvgFontStyle(.sans)), ("font-family=\"Menlo, 'DejaVu Sans Mono'\"", SvgFontStyle(.mono)), ("font-weight=\"600\"", SvgFontStyle(.serif, isBold: true)), ("font-weight=\"500\"", SvgFontStyle(.serif)),
                                       ("style=\"font:italic bold 1px/2 Courier\"", SvgFontStyle(.mono, isBold: true, isItalic: true)), ("font-style=\"oblique\"", SvgFontStyle(.serif, isItalic: true))] {
            styles = []
            let drawn = try rows(picture("<text y=\"1\" \(attributes)>ab</text>", fonts: { style in
                styles.append(style)
                return [BlockFont(isItalic: style.isItalic, letters: "a"), BlockFont(isItalic: style.isItalic, letters: "ab")]
            }))
            XCTAssertEqual(drawn[0], "KK......", attributes)
            XCTAssertEqual(styles, [expected], attributes)
        }
        let slanted = try rows(picture("<text y=\"4\" font-size=\"4\" font-style=\"italic\">a</text>"))
        XCTAssertEqual(slanted, try rows(picture("<path d=\"M0 4L1 0H5L4 4z\"/>")))
        XCTAssertNotEqual(slanted, try rows(picture("<rect width=\"4\" height=\"4\"/>")))
        for (size, width) in [("medium", 16), ("smaller", 8), ("200%", 19), ("1rem", 16), ("x-small", 10), ("2em", 19), ("bogus", 9)] {
            XCTAssertEqual(try rows(picture("<text y=\"20\" font-size=\"\(size)\">a</text>", "viewBox=\"0 0 20 20\" font-size=\"9.6\"")).last?.prefix { $0 == "K" }.count, width, size)
        }
    }

    func testTextThatCannotBeDrawnIsLeftOut() throws {
        try check(##"<rect width="1" height="1"/><text x="2" y="1">a&#x628;b</text><text x="4" y="1">a&#x5D0;</text><text x="2" y="2" writing-mode="tb">ab</text><text x="1" y="1">c</text>"##, "KK......")
        try check(##"<text y="1">a&#x1F600;b&#x4E2D;c</text>"##, "K.K.K...")
        for fonts: SvgFonts in [{ _ in [] }, { _ in [BlockFont(letters: "")] }] { XCTAssertEqual(try rows(picture("<rect width=\"1\" height=\"1\"/><text x=\"2\" y=\"1\">ab</text>", fonts: fonts)), ["K......."] + [String](repeating: "........", count: 3)) }
        for size in ["0", "-1", "nan", "1e38", "1e-38", "1e999"] {
            for name in ["font-size", "x", "dx", "rotate", "textLength", "letter-spacing", "baseline-shift", "stroke-width"] { XCTAssertNotNil(picture("<text y=\"1\" stroke=\"red\" \(name)=\"\(size)\">abc</text>")?.image(scale: 1), name + size) }
        }
    }

    func testLargeTextStaysWithinItsLimits() throws {
        let long = String(repeating: "abc def ", count: 1 << 11), nested = String(repeating: "<tspan dy=\"0\">a", count: 200) + String(repeating: "</tspan>", count: 200)
        for (body, isDrawn) in [("<text y=\"2\">\(long)</text>", true), (String(repeating: "<text y=\"2\">\(long.prefix(4000))</text>", count: 20), true), ("<text y=\"2\">\(nested)</text>", false), ("<text y=\"2\" x=\"\(String(repeating: "1 ", count: 1 << 14))\">ab</text>", true)] {
            let canvas = try XCTUnwrap(SvgCanvas(size: CGSize(width: 8, height: 4), scale: 1, mostWork: 1 << 20)), tree = try XCTUnwrap(SvgTree(Array("<svg font-size=\"1\">\(body)<rect x=\"7\" width=\"1\" height=\"1\" fill=\"red\"/></svg>".utf8)))
            SvgPainter(tree, canvas) { _ in [BlockFont()] }.paint(SIMD2(8, 4), nil, scale: 1)
            let pixels = try XCTUnwrap(canvas.image()?.pixels, String(body.prefix(60)))
            XCTAssertEqual([Array(pixels[28 ..< 32]), Array(pixels[36 ..< 40])], [[0, 0, 255, 255], [0, 0, 0, isDrawn ? 255 : 0]], String(body.prefix(60)))
        }
    }
}
#endif
