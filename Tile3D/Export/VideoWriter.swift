import AVFoundation
import Metal

/// Writes pictures one after the other into an MP4 file.
actor VideoWriter {
    private let writer: AVAssetWriter
    private let receiver: AVAssetWriterInput.PixelBufferReceiver
    private let attributes: CVPixelBufferCreationAttributes
    private let framesPerSecond: Int
    private var count = 0

    init(url: URL, size: PixelSize, framesPerSecond: Int) throws {
        self.framesPerSecond = framesPerSecond
        writer = try AVAssetWriter(url: url, fileType: .mp4)
        // Every device plays H.264, but only up to this size.
        let isLarge = size.width * size.height > 4096 * 2304
        let colors = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: isLarge ? AVVideoCodecType.hevc : .h264,
            AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: colors,
            // Hard pixel edges need far more data than a filmed scene.
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: min(max(size.width * size.height * framesPerSecond / 4, 4_000_000), 80_000_000)]
        ])
        attributes = CVPixelBufferCreationAttributes(
            pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA), size: CVImageSize(width: size.width, height: size.height))
        receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ picture: sending any MTLTexture) async throws {
        var buffer = try CVMutablePixelBuffer(attributes)
        buffer.accessUnsafeMutableRawPlaneBytes { planes in
            guard let plane = planes.first, let bytes = plane.bytes.baseAddress else { return }
            picture.getBytes(
                bytes, bytesPerRow: plane.properties.bytesPerRow,
                from: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0)
        }
        try await receiver.append(CVReadOnlyPixelBuffer(buffer), with: time(count))
        count += 1
    }

    func finish() async throws {
        receiver.finish()
        writer.endSession(atSourceTime: time(count))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    func cancel() { writer.cancelWriting() }

    private func time(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(framesPerSecond)) }
}
