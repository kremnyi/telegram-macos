#if !os(macOS)
import Foundation
@testable import Svg
import XCTest

final class SvgEffectTests: XCTestCase {
    private static let letters = ["00000000": ".", "ff0000ff": "R", "00ff00ff": "G", "0000ffff": "B", "000000ff": "K", "ffffffff": "W", "80000080": "r", "00008080": "b", "00000080": "k"]
    private static let plain = " color-interpolation-filters=\"sRGB\""

    private func file(_ body: String, _ frame: String = "viewBox=\"0 0 6 4\"") -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" \(frame)>\(body)</svg>".utf8)
    }

    private func colors(_ body: String, frame: String = "viewBox=\"0 0 6 4\"", reader: SvgPictureReader? = nil, line: UInt = #line) throws -> [[String]] {
        let image = try XCTUnwrap(SvgColorPicture(file(body, frame), reader: reader)?.image(scale: 1), String(body.prefix(200)), line: line)
        return (0 ..< image.height).map { row in
            (0 ..< image.width).map { column in
                let start = row * image.bytesPerRow + column * 4
                return [2, 1, 0, 3].map { String(Int(image.pixels[start + $0]) + 256, radix: 16).dropFirst() }.joined()
            }
        }
    }

    private func check(_ body: String, _ rows: [String], reader: SvgPictureReader? = nil, line: UInt = #line) throws {
        XCTAssertEqual(try colors(body, reader: reader, line: line).map { $0.map { Self.letters[$0] ?? "<\($0)>" }.joined() }, rows, body, line: line)
    }

    private func color(_ body: String, line: UInt = #line) throws -> String { try colors(body, frame: "viewBox=\"0 0 1 1\"", line: line)[0][0] }

    private func filter(_ steps: String, _ attributes: String = "x=\"-1\" y=\"-1\" width=\"6\" height=\"4\" filterUnits=\"userSpaceOnUse\"") -> String { "<filter id=\"f\" \(attributes)\(Self.plain)>\(steps)</filter>" }

    func testFiltersMoveFillAndJoinPictures() throws {
        let red = ##"<rect x="1" y="1" width="2" height="2" fill="red" filter="url(#f)"/>"##
        try check(filter(##"<feOffset dx="1" dy="1"/>"##) + red, ["......", "......", "..RR..", "......"])
        try check(filter(##"<feOffset dx="1"/>"##, "") + red, ["......", "..RR..", "..RR..", "......"])
        try check(filter(##"<feOffset dx="1"/>"##, ##"x="0" y="0" width="1" height="1""##) + red, ["......", "..R...", "..R...", "......"])
        try check(filter(##"<feOffset dx="1" result="a"/><feOffset in="SourceAlpha" dx="-1"/><feMerge><feMergeNode in="a"/><feMergeNode/></feMerge>"##) + red, ["......", "KKRR..", "KKRR..", "......"])
        try check(filter(##"<feFlood flood-color="blue" x="2" y="0" width="2" height="2" result="b"/><feComposite in="SourceGraphic" in2="b"/>"##) + red, ["..BB..", ".RRB..", ".RR...", "......"])
        for (name, rows) in [("in", ["......", "..R...", "......", "......"]), ("out", ["......", ".R....", ".RR...", "......"]), ("atop", ["..BB..", "..RB..", "......", "......"]), ("xor", ["..BB..", ".R.B..", ".RR...", "......"]), ("lighter", ["..BB..", ".R<ff00ffff>B..", ".RR...", "......"])] {
            try check(filter("<feFlood flood-color=\"blue\" x=\"2\" y=\"0\" width=\"2\" height=\"2\" result=\"b\"/><feComposite in=\"SourceGraphic\" in2=\"b\" operator=\"\(name)\"/>") + red, rows)
        }
        try check(filter(##"<feOffset dx="1" result="a"/><feComposite in="SourceGraphic" in2="a" operator="arithmetic" k2="1" k3="-1"/>"##) + red, ["......", ".R....", ".R....", "......"])
        try check(filter(##"<feMorphology operator="dilate" radius="1 0"/>"##) + red, ["......", "RRRR..", "RRRR..", "......"])
        try check(filter(##"<feMorphology radius="1"/>"##) + ##"<rect width="4" height="3" fill="red" filter="url(#f)"/>"##, ["......", ".RR...", "......", "......"])
        try check(filter(##"<feFlood flood-color="red" width="1" height="1" x="0" y="0" result="a"/><feOffset x="0" y="0" width="2" height="2"/><feTile/>"##) + red, ["R.R.R.", "......", "R.R.R.", "......"].map { String($0.prefix(5)) + "." })
        try check(filter(##"<feOffset dx=".5" dy=".25"/>"##, ##"primitiveUnits="objectBoundingBox" x="-1" y="-1" width="3" height="3""##) + ##"<rect x="1" width="2" height="4" fill="red" filter="url(#f)"/>"##, ["......", "..RR..", "..RR..", "..RR.."])
    }

    func testAShadowOfADrawingProgramHasExactPixels() throws {
        let shadow = ##"<feFlood flood-opacity="0" result="BackgroundImageFix"/><feColorMatrix in="SourceAlpha" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0" result="hardAlpha"/><feOffset dx="1" dy="1"/><feComposite in2="hardAlpha" operator="out"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0.5 0"/><feBlend in2="BackgroundImageFix" result="drop"/><feBlend in="SourceGraphic" in2="drop" result="shape"/>"##
        try check(filter(shadow) + ##"<g filter="url(#f)"><rect x="1" width="2" height="2" fill="red"/></g>"##, [".RR...", ".RRb..", "..bb..", "......"])
        let inner = ##"<feColorMatrix in="SourceAlpha" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0" result="hardAlpha"/><feOffset dy="1"/><feComposite in2="hardAlpha" operator="arithmetic" k2="-1" k3="1"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0"/><feBlend in2="shape"/>"##
        try check(filter(shadow + inner) + ##"<g filter="url(#f)"><rect x="1" width="2" height="2" fill="red"/></g>"##, [".KK...", ".RRb..", "..bb..", "......"])
        try check(filter(##"<feDropShadow dx="1" dy="1" stdDeviation="0" flood-color="blue" flood-opacity=".5"/>"##) + ##"<rect x="1" width="2" height="2" fill="red" filter="url(#f)"/>"##, [".RR...", ".RRb..", "..bb..", "......"])
        try check(##"<rect x="1" width="2" height="2" fill="red" style="filter: drop-shadow(1px 1px rgba(0, 0, 255, .5))"/>"##, [".RR...", ".RRb..", "..bb..", "......"])
        try check(##"<rect x="-3" width="2" height="2" fill="red" filter="drop-shadow(blue 5px 1px 0)"/>"##, ["......", "..BB..", "..BB..", "......"])
        try check(##"<g transform="rotate(90)"><rect x="1" y="-3" width="1" height="2" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"##, ["......", ".RR...", "BB....", "......"])
        try check(##"<g transform="scale(-1 1)"><rect x="-3" y="1" width="1" height="1" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"##, ["......", "..R...", ".B....", "......"])
        let half = filter(##"<feOffset/>"##) + ##"<mask id="m"><rect width="2" height="4" fill="#fff"/></mask><g filter="url(#f)" opacity=".5" mask="url(#m)"><rect width="4" height="2" fill="red"/><rect width="4" height="2" fill="blue"/></g>"##
        try check(half, ["bb....", "bb....", "......", "......"])
    }

    func testBlurHasExactLevels() throws {
        func levels(_ size: String, _ width: Int = 1) throws -> [Int] {
            try colors("<filter id=\"f\" x=\"0\" y=\"0\" width=\"15\" height=\"5\" filterUnits=\"userSpaceOnUse\"\(Self.plain)><feGaussianBlur stdDeviation=\"\(size)\"/></filter><rect x=\"7\" width=\"\(width)\" height=\"5\" filter=\"url(#f)\"/>", frame: "viewBox=\"0 0 15 5\"")[2].compactMap { Int($0.suffix(2), radix: 16) }
        }
        XCTAssertEqual(try levels("0 0"), [0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(try levels("1 0"), [0, 0, 0, 0, 1, 14, 62, 102, 62, 14, 1, 0, 0, 0, 0])
        XCTAssertEqual(try levels("2 0"), [0, 0, 3, 10, 19, 32, 41, 45, 41, 32, 19, 10, 3, 0, 0])
        XCTAssertEqual(try levels("0 1").map { $0 > 0 }, (0 ..< 15).map { $0 == 7 })
        XCTAssertEqual(try levels("-1"), try levels("0"))
        XCTAssertEqual(try levels("1000000"), [Int](repeating: 0, count: 15))
    }

    func testColorsOfAFilterFollowTheirSpace() throws {
        func result(_ steps: String, _ fill: String = "#4080c0", space: String = "sRGB") throws -> String {
            try color("<filter id=\"f\" x=\"0\" y=\"0\" width=\"1\" height=\"1\" color-interpolation-filters=\"\(space)\">\(steps)</filter><rect width=\"1\" height=\"1\" fill=\"\(fill)\" filter=\"url(#f)\"/>")
        }
        XCTAssertEqual(try result(##"<feColorMatrix values="0 1 0 0 0 0 0 1 0 0 1 0 0 0 0 0 0 0 1 0"/>"##), "80c040ff")
        XCTAssertEqual(try result(##"<feColorMatrix values="1 2 3"/>"##), "4080c0ff")
        XCTAssertEqual(try result(##"<feColorMatrix type="saturate" values="0"/>"##), "777777ff")
        XCTAssertEqual(try result(##"<feColorMatrix type="hueRotate" values="360"/>"##), "4080c0ff")
        XCTAssertEqual(try result(##"<feColorMatrix type="luminanceToAlpha"/>"##), "00000077")
        XCTAssertEqual(try result(##"<feComponentTransfer><feFuncR type="table" tableValues="1 0"/><feFuncG type="discrete" tableValues="0 1"/><feFuncB type="linear" slope=".5" intercept=".25"/></feComponentTransfer>"##), "bfffa0ff")
        XCTAssertEqual(try result(##"<feComponentTransfer><feFuncR type="gamma" exponent="2"/><feFuncA type="linear" slope="0" intercept="1"/></feComponentTransfer>"##, "#80808080"), "408080ff")
        let mix = ##"<feFlood flood-color="#fff" flood-opacity=".5"/><feComposite in2="SourceGraphic"/>"##
        XCTAssertEqual(try result(mix, "#000"), "808080ff")
        XCTAssertEqual(try result(mix, "#000", space: "linearRGB"), "bcbcbcff")
        for (mode, expected) in [("normal", "ff8000ff"), ("multiply", "404000ff"), ("screen", "ffc0c0ff"), ("darken", "408000ff"), ("lighten", "ff80c0ff"), ("overlay", "808081ff"), ("hard-light", "ff8000ff"), ("difference", "bf00c0ff"), ("exclusion", "bf7fc0ff"), ("color-dodge", "ffffc0ff"), ("color-burn", "400200ff"), ("soft-light", "808091ff"), ("bogus", "ff8000ff"), ("hue", "a86828ff"), ("saturation", "158affff"), ("color", "c26200ff"), ("luminosity", "64a4e4ff")] {
            XCTAssertEqual(try result("<feFlood flood-color=\"#ff8000\"/><feBlend in2=\"SourceGraphic\" mode=\"\(mode)\"/>"), expected, mode)
        }
        for (function, expected) in [("brightness(50%)", "204060ff"), ("contrast(0)", "808080ff"), ("invert(1)", "bf7f3fff"), ("opacity(.5)", "20406080"), ("grayscale(1)", "777777ff"), ("saturate(1)", "4080c0ff"), ("hue-rotate(1turn)", "4080c0ff"), ("sepia(0)", "4080c0ff"), ("none", "4080c0ff"), ("bogus(1)", "4080c0ff"), ("url(#none) invert(1)", "bf7f3fff")] {
            XCTAssertEqual(try color("<rect width=\"1\" height=\"1\" fill=\"#4080c0\" filter=\"\(function)\"/>"), expected, function)
        }
    }

    func testFiltersThatAreNotDrawnLeaveTheShape() throws {
        let red = [String](repeating: "RR....", count: 4), shape = ##"<rect width="2" height="4" fill="red" filter="url(#f)"/>"##, none = [String](repeating: "......", count: 4)
        try check(shape, red)
        try check(filter(##"<feTurbulence baseFrequency=".1"/><feComposite in2="SourceGraphic" operator="in"/>"##) + shape, red)
        try check(filter("<feBogus/><feOffset in=\"BackgroundImage\"/>", "") + shape, red)
        try check(filter("") + shape, none)
        try check(filter("<feOffset/>", "width=\"0\"") + shape, none)
        try check(filter(##"<feFlood flood-color="red"/>"##, ##"x="0" y="0" width="2" height="4" filterUnits="userSpaceOnUse""##) + ##"<g filter="url(#f)"/>"##, red)
        try check(##"<clipPath id="c"><rect width="2" height="4" filter="opacity(0)"/></clipPath><rect width="6" height="4" fill="red" clip-path="url(#c)"/>"##, red)
    }

    func testPatternsRepeatTheirTile() throws {
        let tile = ##"<rect width="1" height="1" fill="red"/><rect x="1" y="1" width="1" height="1" fill="blue"/>"##, all = ##"<rect width="6" height="4" fill="url(#p)"/>"##, checks = ["R.R.R.", ".B.B.B", "R.R.R.", ".B.B.B"]
        func pattern(_ attributes: String, _ body: String = tile) -> String { "<pattern id=\"p\" \(attributes)>\(body)</pattern>" }
        let units = ##"width="2" height="2" patternUnits="userSpaceOnUse""##
        try check(pattern(units) + all, checks)
        try check(pattern(units + " x=\"1\" y=\"-1\"") + all, ["B.B.B.", ".R.R.R", "B.B.B.", ".R.R.R"])
        try check(pattern(##"width="33.33333%" height=".5""##) + all, checks)
        try check(pattern(##"width="1" height="1" patternContentUnits="objectBoundingBox""##, ##"<rect width=".5" height=".5" fill="red"/>"##) + all, ["RRR...", "RRR...", "......", "......"])
        try check(pattern(units + ##" patternTransform="scale(2 1)""##) + all, ["RR..RR", "..BB..", "RR..RR", "..BB.."])
        try check(pattern(units + ##" viewBox="0 0 4 4""##, ##"<rect width="2" height="4" fill="red"/>"##) + all, [String](repeating: "R.R.R.", count: 4))
        try check(pattern(units + ##" patternTransform="rotate(90)""##) + all, [".R.R.R", "B.B.B.", ".R.R.R", "B.B.B."])
        try check("<pattern id=\"q\" \(units)>\(tile)</pattern>" + pattern(##"href="#q" x="0""##, "") + ##"<path d="M0 1h6" stroke="url(#p)" stroke-width="2"/>"##, Array(checks.prefix(2)) + ["......", "......"])
        try check("<pattern id=\"q\" \(units)>\(tile)</pattern>" + pattern(##"width="3" height="4" patternUnits="userSpaceOnUse""##, ##"<rect width="2" height="4" fill="url(#q)"/>"##) + all, ["R..R..", ".B..B.", "R..R..", ".B..B."])
        try check(pattern(units) + ##"<g opacity=".5"><rect width="6" height="1" fill="url(#p)"/></g><rect y="1" width="6" height="1" fill="url(#p)" fill-opacity=".5"/>"##, ["r.r.r.", ".b.b.b", "......", "......"])
        for body in [pattern(units, ""), pattern("width=\"0\" height=\"1\""), pattern("width=\"-1\" height=\"1\""), pattern("href=\"#p\" width=\"1\" height=\"1\"", "")] { try check(body + all.replacingOccurrences(of: "url(#p)", with: "url(#p) blue"), [String](repeating: "BBBBBB", count: 4)) }
        try check(pattern(units, ##"<rect width="2" height="2" fill="url(#p) red"/>"##) + all, [String](repeating: "RRRRRR", count: 4))
    }

    func testEmbeddedPicturesAreDrawn() throws {
        var asked: [Data] = []
        let reader: SvgPictureReader = { file, allows in
            asked.append(file)
            guard file.first == 1, allows(4) else { return nil }
            return SvgImage(width: 2, height: 2, bytesPerRow: 8, pixels: [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 0, 0, 0, 0])
        }
        func image(_ attributes: String, link: String = "data:image/png;base64,AQ==") -> String { "<image href=\"\(link)\" \(attributes)/>" }
        try check(image("width=\"4\" height=\"4\" image-rendering=\"pixelated\""), ["RRGG..", "RRGG..", "BB....", "BB...."], reader: reader)
        try check(image("width=\"6\" height=\"4\" image-rendering=\"pixelated\""), [".RRGG.", ".RRGG.", ".BB...", ".BB..."], reader: reader)
        try check(image("width=\"6\" height=\"4\" preserveAspectRatio=\"none\" image-rendering=\"pixelated\""), ["RRRGGG", "RRRGGG", "BBB...", "BBB..."], reader: reader)
        try check(image("width=\"4\" height=\"2\" preserveAspectRatio=\"xMidYMin slice\" image-rendering=\"pixelated\""), ["RRGG..", "RRGG..", "......", "......"], reader: reader)
        try check(image("x=\"1\" y=\"1\""), ["......", ".RG...", ".B....", "......"], reader: reader)
        try check(image("height=\"4\" opacity=\".5\" image-rendering=\"pixelated\"", link: " data:;base64,A Q\n").replacingOccurrences(of: "\"4\"", with: "\"2\""), ["r<00800080>....", "b.....", "......", "......"], reader: reader)
        try check(image("width=\"2\" height=\"2\"", link: "data:image/png,%01"), ["RG....", "B.....", "......", "......"], reader: reader)
        try check(##"<clipPath id="c"><rect width="1" height="4"/></clipPath><g clip-path="url(#c)">"## + image("width=\"2\" height=\"2\"") + "</g>", ["R.....", "B.....", "......", "......"], reader: reader)
        try check("<pattern id=\"p\" width=\"1\" height=\"1\" patternContentUnits=\"objectBoundingBox\"><use href=\"#i\" transform=\"scale(.5)\"/></pattern><defs>" + image("id=\"i\" width=\"2\" height=\"2\" image-rendering=\"pixelated\"") + "</defs><rect width=\"4\" height=\"4\" fill=\"url(#p)\"/>", ["RRGG..", "RRGG..", "BB....", "BB...."], reader: reader)
        XCTAssertEqual(asked.count, 9)
        for link in ["picture.png", "file:///etc/hosts", "http://127.0.0.1/a.png", "//a/b.png", "data:image/png;base64", "#i", ""] { try check(image("width=\"4\" height=\"4\"", link: link), [String](repeating: "......", count: 4), reader: reader) }
        XCTAssertEqual(asked.count, 9)
        try check(image("width=\"4\" height=\"4\"", link: "data:,x") + "<rect width=\"1\" height=\"4\" fill=\"red\"/>", [String](repeating: "R.....", count: 4), reader: reader)
        try check(image("width=\"4\" height=\"4\""), [String](repeating: "......", count: 4))
        let large: SvgPictureReader = { _, allows in allows(1 << 25) ? SvgImage(width: 1, height: 1, bytesPerRow: 4, pixels: [255, 255, 255, 255]) : nil }
        try check(image("width=\"4\" height=\"4\""), [String](repeating: "......", count: 4), reader: large)
        let small = try colors(image("width=\"1\" height=\"1\" preserveAspectRatio=\"none\""), frame: "viewBox=\"0 0 1 1\"") { _, _ in SvgImage(width: 5, height: 4, bytesPerRow: 20, pixels: (0 ..< 20).flatMap { $0 % 2 == 0 ? [255, 255, 255, 255] : [0, 0, 0, 255] }) }
        XCTAssertEqual(small, [["808080ff"]])
    }

    func testTheRegionOfAMaskCutsAwayPixels() throws {
        let white = ##"<rect width="6" height="4" fill="#fff"/>"##, red = ##"<rect width="6" height="4" fill="red" mask="url(#m)"/>"##
        try check("<mask id=\"m\" maskUnits=\"userSpaceOnUse\" x=\"1\" y=\"1\" width=\"2\" height=\"50%\">\(white)</mask>" + red, ["......", ".RR...", ".RR...", "......"])
        try check("<mask id=\"m\" x=\".5\" y=\"0\" width=\".5\" height=\"1\">\(white)</mask>" + red, [String](repeating: "...RRR", count: 4))
        try check("<mask id=\"m\" width=\"0\">\(white)</mask>" + red, [String](repeating: "......", count: 4))
        try check("<mask id=\"m\">\(white)</mask>" + red, [String](repeating: "RRRRRR", count: 4))
        try check("<mask id=\"m\" x=\"0\" y=\"0\" width=\"1\" height=\"1\">\(white)</mask><rect x=\"2\" y=\"1\" width=\"2\" height=\"2\" fill=\"red\" stroke=\"blue\" stroke-width=\"2\" mask=\"url(#m)\"/>", ["......", "..BB..", "..BB..", "......"])
    }

    func testClipShapesOfAStyle() throws {
        func check(_ shape: String, _ rows: [String], line: UInt = #line) throws { try self.check("<rect width=\"6\" height=\"4\" fill=\"red\" style=\"clip-path: \(shape)\"/>", rows, line: line) }
        try check("inset(1px)", ["......", ".RRRR.", ".RRRR.", "......"])
        try check("inset(0 50% 25% 1px)", [".RR...", ".RR...", ".RR...", "......"])
        try check("polygon(0 0, 50% 0, 50% 100%, 0 100%)", [String](repeating: "RRR...", count: 4))
        try check("polygon(evenodd, 0 0, 6px 0, 6px 4px, 0 4px, 0 0, 1px 1px, 5px 1px, 5px 3px, 1px 3px, 1px 1px)", ["RRRRRR", "R....R", "R....R", "RRRRRR"])
        try check("circle(99px at left top)", [String](repeating: "RRRRRR", count: 4))
        try check("circle(0)", [String](repeating: "......", count: 4))
        try check("ellipse(99px 99px at 1px 100%)", [String](repeating: "RRRRRR", count: 4))
        for shape in ["bogus(1)", "circle(-1px)", "polygon(1px)", "inset()", "none", "circle", "path('M0 0')"] { try check(shape, [String](repeating: "RRRRRR", count: 4)) }
    }

    func testBlendModesOfGroups() throws {
        let red = ##"<rect width="6" height="4" fill="red"/>"##
        try check(red + ##"<rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/><rect x="2" width="2" height="4" fill="lime" style="mix-blend-mode:screen"/>"##, [String](repeating: "KK<ffff00ff><ffff00ff>RR", count: 4))
        try check(red + ##"<g style="isolation:isolate"><rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/></g>"##, [String](repeating: "GGRRRR", count: 4))
        try check(red + ##"<g style="mix-blend-mode:difference"><rect width="3" height="4" fill="blue"/><rect width="2" height="4" fill="red"/></g>"##, [String](repeating: "KK<ff00ffff>RRR", count: 4))
        try check(##"<rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/>"##, [String](repeating: "GG....", count: 4))
    }

    func testDeepEffectsNeedLittleStack() {
        let units = ##"width="2" height="2" patternUnits="userSpaceOnUse""##
        let patterns = (0 ..< 25).map { "<pattern id=\"p\($0)\" \(units)><rect width=\"2\" height=\"2\" fill=\"url(#p\($0 + 1))\" stroke=\"url(#p\($0 + 1))\" filter=\"drop-shadow(0 0 red)\"/></pattern>" }.joined()
        let data = file(patterns + "<pattern id=\"p25\" \(units)><rect width=\"2\" height=\"2\" fill=\"red\"/></pattern>" + String(repeating: "<g filter=\"drop-shadow(1px 1px red)\" style=\"mix-blend-mode:multiply\">", count: 9) + "<rect width=\"6\" height=\"4\" fill=\"url(#p0)\"/>" + String(repeating: "</g>", count: 9))
        let done = expectation(description: "drawn")
        let thread = Thread {
            XCTAssertEqual(SvgColorPicture(data)?.image(scale: 1)?.pixels.prefix(4), [0, 0, 255, 255])
            done.fulfill()
        }
        thread.stackSize = 1 << 20
        thread.start()
        wait(for: [done], timeout: 60)
    }

    func testHostileEffectsStayWithinTheirLimits() throws {
        func chain(_ count: Int, _ link: (Int) -> String) -> String { (0 ..< count).map(link).joined() }
        let shape = ##"<rect width="6" height="4" fill="red" filter="url(#f)"/>"##, red = [String](repeating: "RRRRRR", count: 4), units = ##"width="2" height="2" patternUnits="userSpaceOnUse""##
        let refused = [
            filter(String(repeating: "<feGaussianBlur stdDeviation=\"2\"/>", count: 9000)) + shape,
            filter("<feMerge>" + String(repeating: "<feMergeNode in=\"SourceGraphic\"/>", count: 40000) + "</feMerge>") + shape,
            filter("<feComponentTransfer><feFuncR type=\"table\" tableValues=\"" + String(repeating: "0 1 ", count: 200_000) + "\"/></feComponentTransfer>") + String(repeating: shape, count: 20),
            "<g filter=\"" + String(repeating: "drop-shadow(1px 1px 9px red) ", count: 64) + "\">" + String(repeating: "<g/>", count: 9) + "</g>",
            "<pattern id=\"p\" \(units)>" + String(repeating: "<path d=\"M0 0h1v1z\"/>", count: 9000) + "</pattern><rect width=\"6\" height=\"4\" fill=\"url(#p)\"/>",
            chain(99) { "<pattern id=\"p\($0)\" href=\"#p\($0 + 1)\"/>" } + String(repeating: "<path d=\"M0 0h1v1z\" fill=\"url(#p0)\"/>", count: 5000),
            String(repeating: "<g style=\"isolation:isolate\"><path d=\"M0 0h1v1z\"/></g>", count: 9000),
        ]
        for body in refused {
            let picture = SvgColorPicture(file(body)), canvas = try XCTUnwrap(SvgCanvas(size: CGSize(width: 6, height: 4), scale: 1, mostWork: 1 << 18))
            XCTAssertNil(picture?.image(on: canvas, scale: 1), String(body.prefix(120)))
        }
        let small = ##"<rect width="6" height="4" fill="red"/>"##
        try check(chain(25) { "<pattern id=\"p\($0)\" \(units)><rect width=\"2\" height=\"2\" fill=\"url(#p\($0 + 1))\"/><rect width=\"2\" height=\"2\" fill=\"url(#p\($0 + 1))\"/></pattern>" } + "<pattern id=\"p25\" \(units)><rect width=\"2\" height=\"2\" fill=\"red\"/></pattern><rect width=\"6\" height=\"4\" fill=\"url(#p0)\"/>", red)
        try check("<pattern id=\"p\" \(units)><rect width=\"2\" height=\"2\" fill=\"url(#q)\"/></pattern><pattern id=\"q\" \(units)><rect width=\"2\" height=\"2\" fill=\"url(#p) red\"/></pattern><rect width=\"6\" height=\"4\" fill=\"url(#p)\"/>", red)
        for size in ["1e38", "-1e38", "nan", "1e999", "99999999999999999999", "1e-45"] {
            for step in ["<feGaussianBlur stdDeviation=\"\(size)\"/>", "<feOffset dx=\"\(size)\" dy=\"\(size)\"/>", "<feMorphology operator=\"dilate\" radius=\"\(size)\"/>", "<feFlood x=\"\(size)\" width=\"\(size)\"/><feTile/>", "<feComposite in2=\"SourceGraphic\" operator=\"arithmetic\" k1=\"\(size)\" k4=\"\(size)\"/>", "<feColorMatrix values=\"\(String(repeating: size + " ", count: 20))\"/>", "<feDropShadow dx=\"\(size)\" stdDeviation=\"\(size)\"/>"] {
                for units in ["", "primitiveUnits=\"objectBoundingBox\"", "filterUnits=\"userSpaceOnUse\" x=\"\(size)\" width=\"\(size)\""] { try check(filter(step, units) + shape + small, red) }
                let canvas = try XCTUnwrap(SvgCanvas(size: CGSize(width: 6, height: 4), scale: 1, mostWork: 1 << 16))
                _ = SvgColorPicture(file(filter(step, "x=\"-1e30\" y=\"-1e30\" width=\"1e38\" height=\"1e38\"") + shape + shape.replacingOccurrences(of: "url(#f)", with: "blur(\(size))")))?.image(on: canvas, scale: 1)
            }
            try check("<pattern id=\"p\" x=\"\(size)\" width=\"\(size)\" height=\"\(size)\" patternTransform=\"scale(\(size))\"><rect width=\"2\" height=\"2\"/></pattern><rect width=\"6\" height=\"4\" fill=\"url(#p)\"/><mask id=\"m\" x=\"\(size)\" width=\"\(size)\">\(small)</mask><rect width=\"6\" height=\"4\" mask=\"url(#m)\"/><rect width=\"6\" height=\"4\" style=\"clip-path:circle(\(size) at \(size) 0)\" filter=\"drop-shadow(\(size) \(size) red)\"/>" + small, red)
        }
    }
}
#endif
