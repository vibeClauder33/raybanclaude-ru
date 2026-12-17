import CoreMedia
import UIKit
import VideoToolbox

/// Unpacks the compressed HEVC (hvc1) frames that the glasses send into pictures.
///
/// `VideoFrame.makeUIImage()` returns nil for hvc1 frames (SDK 1.1.1, Ray-Ban Meta Gen 3), so the frames are
/// decoded here with VideoToolbox. A freshly created decoder waits for a key frame; until then and after
/// errors it returns the last good picture. It may be called from any thread.
final class GlassesVideoDecoder: @unchecked Sendable {
    private let lock = NSLock()
    private var session: VTDecompressionSession?
    private var format: CMFormatDescription?
    private var waitingForKeyFrame = true
    private var failures = 0
    private var lastImage: UIImage?

    func decode(_ sample: CMSampleBuffer) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }

        guard CMSampleBufferGetDataBuffer(sample) != nil,
              let newFormat = CMSampleBufferGetFormatDescription(sample) else { return lastImage }

        if let current = format, !CMFormatDescriptionEqual(current, otherFormatDescription: newFormat) {
            reset()
        }
        if let session, !VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: newFormat) {
            reset()
        }
        if session == nil {
            // Software decoder: iOS removes hardware decoders as soon as the app goes into the background
            // (phone in your pocket), after which the picture would stall until the next key frame.
            let spec = [kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String: false] as CFDictionary
            let output = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA] as CFDictionary
            var created: VTDecompressionSession?
            VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: newFormat,
                                         decoderSpecification: spec, imageBufferAttributes: output,
                                         outputCallback: nil, decompressionSessionOut: &created)
            session = created
            format = newFormat
            waitingForKeyFrame = true
            failures = 0
        }
        guard let session else { return lastImage }

        let keyFrame = Self.isKeyFrame(sample)
        if waitingForKeyFrame && !keyFrame { return lastImage }

        // Without asynchronous flags the handler runs right here, synchronously
        var pixels: CVPixelBuffer?
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [],
                                                       infoFlagsOut: nil) { status, _, buffer, _, _ in
            if status == noErr { pixels = buffer }
        }
        guard status == noErr else {
            failures += 1
            if failures >= 3 { reset() }
            return lastImage
        }
        failures = 0
        if keyFrame { waitingForKeyFrame = false }

        guard let pixels else { return lastImage }
        var picture: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &picture)
        guard let picture else { return lastImage }
        let image = UIImage(cgImage: picture)
        lastImage = image
        return image
    }

    /// Forget the decoder (new camera, new format, repeated errors). The next frame creates a new one.
    func reset() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
        waitingForKeyFrame = true
        failures = 0
    }

    /// Call when the camera is restarted: the old picture must not be passed off as a new one.
    func restart() {
        lock.lock()
        defer { lock.unlock() }
        reset()
        lastImage = nil
    }

    /// HEVC key frame (IRAP, NAL types 16–21). The data is in hvcC form: 4-byte length + NAL unit.
    static func isKeyFrame(_ sample: CMSampleBuffer) -> Bool {
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[CFString: Any]], let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool, notSync {
            return false
        }
        guard let data = CMSampleBufferGetDataBuffer(sample) else { return false }
        let total = CMBlockBufferGetDataLength(data)
        var offset = 0
        while offset + 5 <= total {
            var lengthBE: UInt32 = 0
            guard CMBlockBufferCopyDataBytes(data, atOffset: offset, dataLength: 4, destination: &lengthBE) == kCMBlockBufferNoErr
            else { return false }
            let length = Int(UInt32(bigEndian: lengthBE))
            offset += 4
            guard length > 0, offset + length <= total else { return false }
            var header: UInt8 = 0
            guard CMBlockBufferCopyDataBytes(data, atOffset: offset, dataLength: 1, destination: &header) == kCMBlockBufferNoErr
            else { return false }
            let type = (header >> 1) & 0x3F
            if type >= 16 && type <= 21 { return true }
            offset += length
        }
        return false
    }
}
