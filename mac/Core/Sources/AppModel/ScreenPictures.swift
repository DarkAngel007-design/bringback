import Core
import CoreMedia
import Foundation

/// Turns what the phone sends into pictures that macOS can draw.
///
/// Android puts a start code before each unit of H.264, and macOS wants its length there.
public struct ScreenPictures {
    /// How large the pictures are, once the phone has said it.
    public var size: CGSize? {
        format.map { CMVideoFormatDescriptionGetPresentationDimensions(
            $0, usePixelAspectRatio: false, useCleanAperture: true
        ) }
    }

    private var format: CMVideoFormatDescription?
    /// After new settings, or if one was lost, only a picture that needs no other one is of use.
    private var needsKey = true

    public init() {}

    /// Something to draw right away, or nil if this part has nothing for it.
    public mutating func sample(for part: ScreenPart) -> CMSampleBuffer? {
        switch part.kind {
        case .alive: return nil
        case .setup:
            format = Self.format(from: Self.units(in: part.data))
            needsKey = true
            return nil
        case .key: needsKey = false
        case .picture: if needsKey { return nil }
        }
        guard let format else { return nil }
        return Self.sample(Self.units(in: part.data), format: format, isKey: part.kind == .key)
    }

    /// Call when drawing has failed, to start again with the next whole picture.
    public mutating func startAgain() { needsKey = true }

    static func units(in data: Data) -> [Data] {
        let code = Data([0, 0, 1])
        var units: [Data] = []
        var next = data.range(of: code)
        while let start = next?.upperBound {
            next = data.range(of: code, in: start..<data.endIndex)
            var end = next?.lowerBound ?? data.endIndex
            // A unit never ends in a zero, so these belong to the next start code.
            while end > start, data[end - 1] == 0 { end -= 1 }
            if end > start { units.append(data[start..<end]) }
        }
        return units
    }

    private static func format(from units: [Data]) -> CMVideoFormatDescription? {
        // The lowest five bits say what a unit is.
        guard let sequence = units.first(where: { $0.first.map { $0 & 31 } == 7 }),
              let picture = units.first(where: { $0.first.map { $0 & 31 } == 8 })
        else { return nil }
        let (first, second) = ([UInt8](sequence), [UInt8](picture))
        var format: CMVideoFormatDescription?
        first.withUnsafeBufferPointer { first in
            second.withUnsafeBufferPointer { second in
                guard let one = first.baseAddress, let two = second.baseAddress else { return }
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: [one, two],
                    parameterSetSizes: [first.count, second.count], nalUnitHeaderLength: 4,
                    formatDescriptionOut: &format
                )
            }
        }
        return format
    }

    private static func sample(_ units: [Data], format: CMVideoFormatDescription, isKey: Bool) -> CMSampleBuffer? {
        var bytes = Data()
        for unit in units {
            withUnsafeBytes(of: UInt32(unit.count).bigEndian) { bytes.append(contentsOf: $0) }
            bytes.append(unit)
        }
        guard !bytes.isEmpty, let block = try? CMBlockBuffer(length: bytes.count) else { return nil }
        let isCopied = bytes.withUnsafeBytes { raw in
            guard let start = raw.baseAddress else { return false }
            return CMBlockBufferReplaceDataBytes(
                with: start, blockBuffer: block, offsetIntoDestination: 0, dataLength: raw.count
            ) == kCMBlockBufferNoErr
        }
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
            sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: [bytes.count], sampleBufferOut: &sample
        )
        guard isCopied, let sample else { return nil }
        // As soon as it is here. There is no sound that it would have to wait for.
        sample.sampleAttachments[0][.displayImmediately] = true
        sample.sampleAttachments[0][.notSync] = !isKey
        return sample
    }
}
