import AVFoundation
import CoreImage

/// Writes finished frames and sound to a movie file. Use from one queue only.
final class Recorder {
    let url: URL
    let size: CGSize
    private(set) var firstFrame: CGImage?
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private let audio: AVAssetWriterInput?
    private var start: CMTime?
    private var last = CMTime.invalid
    private static let space = CGColorSpace(name: CGColorSpace.itur_709) ?? Grader.sRGB

    init?(url: URL, like picture: CGSize, sound: Bool) {
        // Encoders need even sizes.
        size = CGSize(width: (picture.width / 2).rounded(.down) * 2, height: (picture.height / 2).rounded(.down) * 2)
        self.url = url
        guard size.width > 0, size.height > 0, let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return nil }
        self.writer = writer
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 14_000_000]
        ])
        video.expectsMediaDataInRealTime = true
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ])
        if sound {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000
            ])
            input.expectsMediaDataInRealTime = true
            audio = input
        } else {
            audio = nil
        }
        guard writer.canAdd(video) else { return nil }
        writer.add(video)
        if let audio, writer.canAdd(audio) { writer.add(audio) }
        guard writer.startWriting() else { return nil }
    }

    var seconds: Double { start.map { max((last - $0).seconds, 0) } ?? 0 }
    var failed: Bool { writer.status == .failed }

    /// Adds a frame, and returns it as stored so the viewfinder needn't draw it twice.
    @discardableResult
    func add(_ image: CIImage, at time: CMTime) -> CIImage? {
        guard writer.status == .writing, !last.isValid || time > last else { return nil }
        if start == nil {
            writer.startSession(atSourceTime: time)
            start = time
        }
        guard video.isReadyForMoreMediaData, let pool = pixels.pixelBufferPool else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { return nil }
        // Zooming changes the crop by a few pixels, so always fit the size the movie began with.
        let fitted = image.transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width, y: size.height / image.extent.height))
        Grader.context.render(fitted, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.space)
        guard pixels.append(buffer, withPresentationTime: time) else { return nil }
        last = time
        let stored = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: Self.space])
        if firstFrame == nil { firstFrame = Grader.context.createCGImage(stored, from: stored.extent) }
        return stored
    }

    func add(sound: CMSampleBuffer, old: Bool) {
        guard let audio, let start, writer.status == .writing, audio.isReadyForMoreMediaData,
              CMSampleBufferGetPresentationTimeStamp(sound) >= start else { return }
        if old { age(sound) }
        audio.append(sound)
    }

    private var tone: Float = 0

    /// Dulls the treble and adds a little hiss, like a cassette's mono track.
    private func age(_ sound: CMSampleBuffer) {
        guard let format = CMSampleBufferGetFormatDescription(sound),
              let kind = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              kind.mFormatID == kAudioFormatLinearPCM, kind.mBitsPerChannel == 16, kind.mChannelsPerFrame == 1,
              kind.mFormatFlags & kAudioFormatFlagIsFloat == 0, kind.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              let block = CMSampleBufferGetDataBuffer(sound) else { return }
        var length = 0
        var bytes: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &length, totalLengthOut: nil, dataPointerOut: &bytes) == noErr,
              let bytes else { return }
        bytes.withMemoryRebound(to: Int16.self, capacity: length / 2) { samples in
            for i in 0..<(length / 2) {
                tone += 0.45 * (Float(samples[i]) - tone)
                samples[i] = Int16(max(-32_000, min(32_000, tone + Float.random(in: -70...70))))
            }
        }
    }

    /// Closes the file. `done` gets false if there is nothing worth keeping.
    func finish(_ done: @escaping (Bool) -> Void) {
        guard writer.status == .writing, start != nil, last.isValid else {
            writer.cancelWriting()
            return done(false)
        }
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [writer] in done(writer.status == .completed) }
    }
}
