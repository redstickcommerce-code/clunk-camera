import CoreImage
import UIKit
import XCTest
@testable import Clunk

final class GraderTests: XCTestCase {
    private func solid(_ v: CGFloat, _ w: CGFloat = 1440, _ h: CGFloat = 1080) -> CIImage {
        CIImage(color: CIColor(red: v, green: v, blue: v, colorSpace: Grader.sRGB)!).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    private func pixel(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        var out = [UInt8](repeating: 0, count: 4)
        Grader.context.render(image, toBitmap: &out, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                              format: .RGBA8, colorSpace: Grader.sRGB)
        return out.map(Int.init)
    }

    func testShapes() {
        for (w, h) in [(1440.0, 1080.0), (1080.0, 1440.0)] {
            for ratio in Camera.ratios.map(\.1) {
                var edit = Edit()
                edit.ratio = ratio
                edit.zoom = 2
                edit.straighten = 7
                edit.panX = 1
                edit.panY = -1
                let e = Grader.shape(solid(0.5, w, h), edit).extent
                XCTAssertEqual(e.origin, .zero)
                XCTAssertEqual(min(e.width, e.height) / max(e.width, e.height), ratio, accuracy: 0.01)
                if ratio < 1 { XCTAssertEqual(e.width > e.height, w > h) }
                XCTAssertEqual(pixel(Grader.shape(solid(0.5, w, h), edit), 1, 1)[3], 255, "empty corner")
            }
        }
        var turned = Edit()
        turned.turns = 1
        let e = Grader.shape(solid(0.5), turned).extent
        XCTAssertLessThan(e.width, e.height)
    }

    func testRotateIsClockwiseAndPanFollowsScreen() {
        // Red on the left half, blue on the right.
        let red = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 600))
        let both = red.composited(over: CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600)))
        var edit = Edit()
        edit.ratio = 0
        edit.turns = 1
        let turned = Grader.shape(both, edit)
        XCTAssertGreaterThan(pixel(turned, 300, 790)[0], 200, "left side should end up on top")
        edit.turns = 0
        edit.zoom = 2
        edit.panX = -1
        XCTAssertGreaterThan(pixel(Grader.shape(both, edit), 390, 100)[0], 200, "panning left shows the left")
    }

    func testStandingFramesUp() {
        // With the top of the phone pointing left, its right-hand side is up.
        let frame = CIImage(color: .red).cropped(to: CGRect(x: 300, y: 0, width: 300, height: 800))
            .composited(over: CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 800)))
        for (hold, x, y) in [(Hold.left, 400.0, 550.0), (.right, 400.0, 50.0)] {
            let stood = Grader.stand(frame, hold)
            XCTAssertEqual(stood.extent, CGRect(x: 0, y: 0, width: 800, height: 600))
            XCTAssertGreaterThan(pixel(stood, x, y)[0], 200, "\(hold)")
            let back = Grader.lay(stood, hold)
            XCTAssertEqual(back.extent, frame.extent)
            XCTAssertGreaterThan(pixel(back, 550, 400)[0], 200, "\(hold) should come back as it was")
        }
    }

    func testPlainLookKeepsTones() {
        for v in [0.1, 0.5, 0.9] {
            let p = pixel(Grader.grade(solid(v), Recipe(Edit())), 700, 500)
            XCTAssertEqual(Double(p[0]), v * 255, accuracy: 6)
            XCTAssertEqual(Double(p[1]), v * 255, accuracy: 6)
        }
    }

    func testGrainKeepsBrightness() {
        var edit = Edit()
        edit.grain = 1
        let image = Grader.grade(solid(0.5), Recipe(edit))
        var sum = 0
        for i in 0..<200 {
            let p: [Int] = pixel(image, CGFloat(i * 7), CGFloat(i * 5))
            sum += p[1]
        }
        XCTAssertEqual(Double(sum) / 200, 127, accuracy: 30)
    }

    func testAids() {
        let aids = Aids(zebra: true, peaking: false, histogram: 1)
        func colours(_ v: CGFloat, _ aids: Aids) -> Set<[Int]> {
            let shown = Grader.preview(solid(v), Recipe(Edit()), punch: 1, aids: aids).shown
            return Set((0..<40).map { pixel(shown, CGFloat($0 + 300), 300) })
        }
        XCTAssertEqual(colours(0.5, aids).count, 1, "mid grey needs no zebra")
        XCTAssertGreaterThan(colours(1, aids).count, 1, "white should be striped")
        XCTAssertGreaterThan(colours(0, aids).count, 1, "black should be striped")

        let edge = solid(0.9, 540, 1440).composited(over: solid(0.1, 1080, 1440))
        let shown = Grader.preview(edge, Recipe(Edit()), punch: 1, aids: Aids(zebra: false, peaking: true, histogram: 0)).shown
        let line = (530..<550).map { pixel(shown, CGFloat($0), 700) }
        XCTAssertTrue(line.contains { $0[1] > 200 && $0[0] < 180 }, "sharp edge should be green: \(line)")
        XCTAssertEqual(pixel(shown, 200, 700)[1], pixel(shown, 200, 700)[0], "flat area stays clean")
    }

    func testHistogram() {
        let lists = Grader.histogram(solid(0.5), mono: false)
        XCTAssertEqual(lists.count, 3)
        let top = lists[0].enumerated().max { $0.element < $1.element }!.offset
        XCTAssertEqual(Double(top), 32, accuracy: 3)
        XCTAssertEqual(Grader.histogram(solid(0.2), mono: true).count, 1)
    }

    func testFinishedFiles() throws {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { c in
            UIColor.orange.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        }.jpegData(compressionQuality: 0.9)!
        for heic in [false, true] {
            var edit = Edit()
            edit.look = "porch"
            edit.range = 2
            edit.grain = 0.2
            edit.stamp = true
            edit.flip = true
            let data = try XCTUnwrap(Grader.develop(photo: photo, dng: nil, natural: true, recipe: Recipe(edit), heic: heic, date: Date()))
            let image = try XCTUnwrap(UIImage(data: data))
            XCTAssertGreaterThan(image.size.width, image.size.height)
        }
    }

    func testCubeFile() throws {
        var text = "TITLE \"t\"\nLUT_3D_SIZE 2\n"
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { text += "\(r) \(g) \(b)\n" } } }
        let c = try XCTUnwrap(LUT(text: text)).sample(RGB(0.25, 0.5, 0.75))
        XCTAssertEqual(c.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(c.z, 0.75, accuracy: 0.001)
        XCTAssertNil(LUT(text: "LUT_3D_SIZE 2\n0 0 0"))
    }
}
