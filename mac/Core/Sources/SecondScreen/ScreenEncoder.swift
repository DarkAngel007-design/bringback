import AppModel
import Core
import CoreMedia
import Foundation
import VideoToolbox

/// Turns pictures into H.264 with the Mac's video chip. One at a time, each of them right away.
///
/// Unchecked, because only the task that sends to the phone ever touches it.
final class ScreenEncoder: @unchecked Sendable {
    private let session: VTCompressionSession
    private var count: Int64 = 0

    init(width: Int, height: Int, isLow: Bool) throws {
        var session: VTCompressionSession?
        let quick = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        let result = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: quick, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &session
        )
        guard let session else { throw PhoneScreen.Failure(what: "No encoder: \(result)") }
        self.session = session
        let wishes: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_AverageBitRate: isLow ? 5_000_000 : max(14_000_000, width * height * 3),
            kVTCompressionPropertyKey_ExpectedFrameRate: isLow ? 30 : 60,
            // Nothing gets lost on the way, so whole pictures are hardly ever needed.
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 10
        ]
        for (key, value) in wishes { VTSessionSetProperty(session, key: key, value: value as CFTypeRef) }
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    deinit { VTCompressionSessionInvalidate(session) }

    /// The settings come along with every whole picture.
    func encode(_ picture: CVPixelBuffer) async -> [ScreenPart]? {
        count += 1
        let time = CMTime(value: count, timescale: 60)
        return await withCheckedContinuation { waiting in
            let result = VTCompressionSessionEncodeFrame(
                session, imageBuffer: picture, presentationTimeStamp: time, duration: .invalid,
                frameProperties: nil, infoFlagsOut: nil
            ) { status, _, sample in
                guard status == noErr, let sample, let part = ScreenPictures.part(from: sample) else {
                    return waiting.resume(returning: nil)
                }
                let setup = part.kind == .key ? sample.formatDescription.flatMap(ScreenPictures.setup) : nil
                waiting.resume(returning: [setup, part].compactMap { $0 })
            }
            // Then nobody calls back.
            if result != noErr { waiting.resume(returning: nil) }
        }
    }
}
