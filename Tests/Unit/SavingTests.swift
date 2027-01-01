import ImageIO
import Photos
import UIKit
import XCTest
@testable import Clunk

/// Really saves to the simulator's Photos library. The build grants permission beforehand.
final class SavingTests: XCTestCase {
    /// A full-size JPEG carrying the kind of notes an iPhone camera writes.
    private func cameraPhoto() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: format).image { c in
            UIColor.orange.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 4032, height: 3024))
        }
        let notes: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone 13", kCGImagePropertyTIFFOrientation: 6],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifISOSpeedRatings: [64], kCGImagePropertyExifExposureTime: 0.01,
                                             kCGImagePropertyExifDateTimeOriginal: "2027:01:01 12:00:00"],
            kCGImagePropertyMakerAppleDictionary: ["1": 14, "4": 1, "8": [0.0, -1.0, 0.1], "14": 4, "17": UUID().uuidString]
        ]
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(picture.cgImage), notes as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return data as Data
    }

    func testSavesToPhotos() throws {
        XCTAssertEqual(PHPhotoLibrary.authorizationStatus(for: .addOnly), .authorized, "the build should have granted permission")
        let photo = try cameraPhoto()
        for heic in [false, true] {
            var edit = Edit()
            edit.look = "porch"
            let done = try XCTUnwrap(Grader.develop(photo: photo, dng: nil, natural: false, recipe: Recipe(edit), heic: heic, date: Date()))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(done as CFData, nil))
            let kept = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertNil(kept[kCGImagePropertyMakerAppleDictionary])
            XCTAssertEqual((kept[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String, "iPhone 13")
            let saved = expectation(description: "saved")
            PhotoSaver.save(done, dng: nil) { problem in
                XCTAssertNil(problem)
                XCTAssertNil(UserDefaults.standard.string(forKey: PhotoSaver.problemKey), "the first attempt should work")
                saved.fulfill()
            }
            wait(for: [saved], timeout: 30)
        }
    }

    /// Photos may take or refuse a broken RAW file, but the photo itself must be saved either way.
    func testBrokenRAWNeverLosesThePhoto() throws {
        let saved = expectation(description: "saved")
        PhotoSaver.save(try cameraPhoto(), dng: Data("not a RAW file".utf8)) { problem in
            XCTAssertTrue(problem == nil || problem == "Saved, but without the RAW file", problem ?? "")
            saved.fulfill()
        }
        wait(for: [saved], timeout: 30)
    }

    func testRefusalGivesAReason() {
        let refused = expectation(description: "refused")
        PhotoSaver.save(Data("not a picture".utf8), dng: nil) { problem in
            XCTAssertEqual(problem, "Photos refused that one (photo: PHPhotosErrorDomain 3302)")
            XCTAssertTrue(UserDefaults.standard.string(forKey: PhotoSaver.problemKey)?.hasSuffix("plain photo: unreadable") == true)
            UserDefaults.standard.removeObject(forKey: PhotoSaver.problemKey)
            refused.fulfill()
        }
        wait(for: [refused], timeout: 30)
    }
}
