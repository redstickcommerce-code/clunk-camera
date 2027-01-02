import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import XCTest
@testable import Clunk

final class VideoTests: XCTestCase {
    /// A simple evening scene with strong edges and colours.
    private func scene(_ size: CGSize) -> CIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let w = size.width, h = size.height
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { c in
            let sky = CGGradient(colorsSpace: nil, colors: [UIColor.systemIndigo.cgColor, UIColor.orange.cgColor] as CFArray, locations: nil)!
            c.cgContext.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: h * 0.7), options: [.drawsAfterEndLocation])
            UIColor.yellow.setFill()
            c.cgContext.fillEllipse(in: CGRect(x: w * 0.6, y: h * 0.25, width: w * 0.2, height: w * 0.2))
            UIColor(red: 0.1, green: 0.3, blue: 0.15, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: h * 0.7, width: w, height: h * 0.3))
            UIColor.red.setFill()
            c.fill(CGRect(x: w * 0.15, y: h * 0.45, width: w * 0.3, height: h * 0.3))
            UIColor.white.setFill()
            c.fill(CGRect(x: w * 0.25, y: h * 0.55, width: w * 0.08, height: h * 0.2))
        }
        return CIImage(cgImage: picture.cgImage!)
    }

    func testFilterKeepsShapeAndShowsSamples() {
        for (name, size, wear, time) in [("VHS portrait", CGSize(width: 1080, height: 1440), Float(0.5), 0.8),
                                         ("VHS landscape worn", CGSize(width: 1440, height: 1080), Float(1), 0.7),
                                         ("VHS fresh", CGSize(width: 1080, height: 1440), Float(0), 3)] {
            let source = scene(size)
            let image = VHS.dated(VHS.play(source, Tape(wear: wear), time: time), Date())
            XCTAssertEqual(image.extent, source.extent)
            let cg = Grader.context.createCGImage(image, from: image.extent)!
            let shot = XCTAttachment(image: UIImage(cgImage: cg))
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    private func keep(_ image: CIImage, _ name: String) {
        let shot = XCTAttachment(image: UIImage(cgImage: Grader.context.createCGImage(image, from: image.extent)!))
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func mean(_ image: CIImage, in area: CGRect) -> [Float] {
        let f = CIFilter.areaAverage()
        f.inputImage = image
        f.extent = area
        var out = [Float](repeating: 0, count: 4)
        Grader.context.render(f.outputImage!, toBitmap: &out, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                              format: .RGBAf, colorSpace: nil)
        return out
    }

    func testEveryReelKeepsShapeAndShowsSamples() {
        for reel in [Reel.super8, .miniDV, .tube] {
            for (size, wear, time) in [(CGSize(width: 1080, height: 1440), Float(0.5), 1.1),
                                       (CGSize(width: 1440, height: 1080), Float(1), 2.2),
                                       (CGSize(width: 1080, height: 1440), Float(0), 5.0)] {
                let source = scene(size)
                let image = Projector().play(source, Tape(reel: reel, wear: wear), time: time, date: Date())
                XCTAssertEqual(image.extent, source.extent)
                let level = mean(image, in: image.extent)
                XCTAssertEqual(level[3], 1, accuracy: 0.01, "\(reel.rawValue) should stay solid")
                XCTAssertGreaterThan(level[0] + level[1] + level[2], 0.2, "\(reel.rawValue) should not go dark")
                keep(image, "reel \(reel.rawValue) \(wear)")
            }
        }
        let source = scene(CGSize(width: 300, height: 400))
        XCTAssertTrue(Projector().play(source, Tape(reel: .clean), time: 1, date: Date()) === source)
    }

    /// A light crossing a dark room should leave a tail behind it, longer with the dial up, that fades away.
    func testTubeLeavesTrails() {
        let size = CGSize(width: 1440, height: 1080)
        let room = CIImage(color: CIColor(red: 0.03, green: 0.03, blue: 0.05)).cropped(to: CGRect(origin: .zero, size: size))
        func lamp(_ x: CGFloat) -> CIImage {
            CIImage(color: .white).cropped(to: CGRect(x: x, y: 500, width: 70, height: 70)).composited(over: room)
        }
        let passed = CGRect(x: 760, y: 515, width: 40, height: 40)
        var tails: [Float] = []
        for wear in [Float(0), 1] {
            let projector = Projector()
            let tape = Tape(reel: .tube, wear: wear)
            var image = room
            for i in 0...20 { image = projector.play(lamp(200 + CGFloat(i) * 40), tape, time: 100 + Double(i) / 30, date: Date()) }
            keep(image, "reel Tube trail \(wear)")
            tails.append(mean(image, in: passed)[0])
            for i in 21...110 { image = projector.play(room, tape, time: 100 + Double(i) / 30, date: Date()) }
            let never = Projector().play(room, tape, time: 104, date: Date())
            XCTAssertEqual(mean(image, in: passed)[0], mean(never, in: passed)[0], accuracy: 0.005, "the trail should fade away")
            XCTAssertLessThan(mean(never, in: passed)[0], 0.05, "a dark room should stay dark")
        }
        XCTAssertGreaterThan(tails[1], tails[0] + 0.1)
    }

    func testOldSound() {
        func play(_ reel: Reel, _ input: [Int16]) -> [Int16] {
            var sound = OldSound()
            var out = input
            // In pieces, as the microphone delivers it.
            for start in stride(from: 0, to: out.count, by: 1000) {
                out[start..<min(start + 1000, out.count)].withUnsafeMutableBufferPointer { sound.play($0, rate: 44_100, as: reel) }
            }
            return out
        }
        func power(_ s: [Int16]) -> Double { (s.reduce(0) { $0 + Double($1) * Double($1) } / Double(s.count)).squareRoot() }
        let silence = [Int16](repeating: 0, count: 44_100)
        let voice = (0..<44_100).map { Int16(8000 * sin(Double($0) * 2 * .pi * 600 / 44_100)) }
        let loud = (0..<44_100).map { $0 / 40 % 2 == 0 ? Int16.max : Int16.min }
        for reel in Reel.allCases {
            print("sound \(reel.rawValue): silence \(power(play(reel, silence))), voice \(power(play(reel, voice)))")
            _ = play(reel, loud)
            XCTAssertGreaterThan(power(play(reel, voice)), 2500, "a voice should stay clear on \(reel.rawValue)")
        }
        XCTAssertEqual(play(.miniDV, voice), voice)
        XCTAssertGreaterThan(power(play(.super8, silence)), 50, "the projector should be heard")
        XCTAssertLessThan(power(play(.super8, silence)), 1000)
    }

    /// The glitch band should be broken up by white dashes, not buried under them.
    func testTrackingBandStaysSeeThrough() {
        let area = CGRect(x: 0, y: 0, width: 1080, height: 110)
        let black = CIImage(color: .black).cropped(to: area)
        for level in [Float(0.72), 0.82] {
            let mean = CIFilter.areaAverage()
            mean.inputImage = VHS.flecks(black, in: area, unit: 1, level: level)
            mean.extent = area
            var out = [Float](repeating: 0, count: 4)
            Grader.context.render(mean.outputImage!, toBitmap: &out, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                  format: .RGBAf, colorSpace: nil)
            print("fleck cover at \(level): \(out[0])")
            XCTAssertGreaterThan(out[0], 0.01)
            XCTAssertLessThan(out[0], 0.3)
        }
    }

    func testRecordingMakesPlayableMovie() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let recorder = try XCTUnwrap(Recorder(url: url, like: CGSize(width: 721, height: 961), sound: false))
        let source = scene(CGSize(width: 721, height: 961))
        var kept = 0
        for i in 0..<45 {
            // Zooming mid-recording changes the picture size slightly.
            let frame = i < 20 ? source : source.cropped(to: CGRect(x: 0, y: 0, width: 360, height: 480))
            if recorder.add(VHS.play(frame, Tape(), time: Double(i) / 30), at: CMTime(value: CMTimeValue(900 + i), timescale: 30)) != nil { kept += 1 }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThan(kept, 30)
        let good = await withCheckedContinuation { c in recorder.finish { c.resume(returning: $0) } }
        XCTAssertTrue(good)
        let movie = AVURLAsset(url: url)
        let length = try await movie.load(.duration).seconds
        XCTAssertEqual(length, 1.5, accuracy: 0.3)
        let tracks = try await movie.loadTracks(withMediaType: .video)
        let size = try await tracks[0].load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 720, height: 960))
        XCTAssertNotNil(recorder.firstFrame)
    }

    func testOldRollStillOpens() throws {
        let old = #"{"id":"a","date":0,"taken":EDIT,"edit":EDIT,"natural":false,"hasDNG":false,"favorite":true}"#
        let edit = String(data: try JSONEncoder().encode(Edit()), encoding: .utf8)!
        let shot = try JSONDecoder().decode(Shot.self, from: Data(old.replacingOccurrences(of: "EDIT", with: edit).utf8))
        XCTAssertFalse(shot.isMovie)
    }
}
