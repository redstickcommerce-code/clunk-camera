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
