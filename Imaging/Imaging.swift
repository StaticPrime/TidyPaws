import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import os
import TidyPawsKit
import UniformTypeIdentifiers
import Vision

/// TidyPaws' Imaging service: it looks at pictures for Similar Images. It's sandboxed with no network and no files of
/// its own, and reads only the files TidyPaws Helper hands it already open, so whatever a damaged or booby-trapped
/// picture does to the code that decodes it stays in here. For each picture it makes a 512-pixel thumbnail with ImageIO
/// (turned the way the camera says, and from a RAW file's own preview where that's big enough), then works out from the
/// thumbnail Vision's feature print, how sharp it is, how well faces came out and, on macOS 15 and later, how good it
/// looks. It leaves when the Helper has no more for it.
final class Imaging: NSObject, ImagingService, @unchecked Sendable {
    /// How many pictures of a batch are looked at at once: a few, as decoding a big picture takes a lot of memory.
    private let lanes = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 4))
    private let work = DispatchQueue(label: "imaging", qos: .utility, attributes: .concurrent)

    func describe(_ request: Data, files: [FileHandle], reply: @escaping @Sendable (Data) -> Void) {
        let handed = Handed(files)
        work.async { [self] in reply(Wire.encode(describe(Wire.decode(ImagingRequest.self, from: request), handed.files))) }
    }

    private struct Handed: @unchecked Sendable {
        let files: [FileHandle]
        init(_ files: [FileHandle]) { self.files = files }
    }

    private func describe(_ request: ImagingRequest?, _ files: [FileHandle]) -> ImagingReply {
        guard let request, request.names.count == files.count, files.count <= ImagingRequest.largestBatch else {
            return ImagingReply(error: "The request wasn’t understood.")
        }
        guard request.revision == ImageAnalysis.revision else {
            return ImagingReply(error: "This version of the Imaging service makes feature prints of another revision.")
        }
        let size = min(max(request.thumbnailSize, 64), 2048)
        let results = OSAllocatedUnfairLock(initialState: [ImagingResult](repeating: ImagingResult(), count: files.count))
        let lanes = min(lanes, files.count)
        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
            for index in stride(from: lane, to: files.count, by: lanes) {
                let result = autoreleasepool {
                    Picture.analyse(files[index].fileDescriptor, name: request.names[index], thumbnailSize: size)
                }
                results.withLock { $0[index] = result }
            }
        }
        return ImagingReply(results: results.withLock { $0 })
    }
}

/// Looking at one picture.
enum Picture {
    /// Pictures bigger than this aren't decoded: a thumbnail of one would take more memory than it's worth.
    static let mostPixels = 250_000_000

    static func analyse(_ descriptor: Int32, name: String, thumbnailSize: Int) -> ImagingResult {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return ImagingResult(error: "It isn’t a plain file.")
        }
        // SF_DATALESS: only in iCloud. Reading it would download it.
        guard info.st_flags & 0x4000_0000 == 0 else { return ImagingResult(error: "It’s only in iCloud.") }
        guard let source = source(descriptor, size: Int64(info.st_size), name: name), CGImageSourceGetCount(source) > 0 else {
            return ImagingResult(error: "It couldn’t be read as a picture.")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard width * height <= mostPixels else { return ImagingResult(error: "It’s too big to look at.") }
        guard let thumbnail = thumbnail(source, size: thumbnailSize, longerSide: max(width, height)) else {
            return ImagingResult(error: "It couldn’t be read as a picture.")
        }
        guard let vector = featurePrint(thumbnail) else {
            return ImagingResult(error: "Vision couldn’t make out what it shows.")
        }
        let handler = VNImageRequestHandler(cgImage: thumbnail, orientation: .up, options: [:])
        let (aesthetics, isUtility) = looks(handler)
        let analysis = ImageAnalysis(vector: vector, sharpness: sharpness(thumbnail), faceQuality: faceQuality(handler),
                                     aesthetics: aesthetics, isUtility: isUtility,
                                     pixelWidth: width > 0 ? width : thumbnail.width,
                                     pixelHeight: height > 0 ? height : thumbnail.height, taken: taken(properties))
        return ImagingResult(analysis: analysis)
    }

    // MARK: Reading

    /// The picture, read from the open file only as ImageIO asks for each part, so a RAW file's preview is found
    /// without reading the whole file in. The file's name says what kind of picture to expect.
    static func source(_ descriptor: Int32, size: Int64, name: String) -> CGImageSource? {
        let info = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<Int32>.size, alignment: MemoryLayout<Int32>.alignment)
        info.storeBytes(of: descriptor, as: Int32.self)
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, position, count in
                guard let info else { return 0 }
                let descriptor = info.load(as: Int32.self)
                var filled = 0
                while filled < count {
                    let read = pread(descriptor, buffer + filled, count - filled, position + off_t(filled))
                    if read < 0, errno == EINTR { continue }
                    if read <= 0 { break }
                    filled += read
                }
                return filled
            },
            releaseInfo: { info in info?.deallocate() })
        guard let provider = CGDataProvider(directInfo: info, size: size, callbacks: &callbacks) else {
            info.deallocate()
            return nil
        }
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            options[kCGImageSourceTypeIdentifierHint] = type.identifier
        }
        return CGImageSourceCreateWithDataProvider(provider, options as CFDictionary)
    }

    /// A thumbnail no bigger than `size` on its longer side, turned the way the camera says. A preview the file keeps
    /// is quickest, a RAW file's especially, but only if it's big enough to judge: a JPEG's 160-pixel preview isn't.
    static func thumbnail(_ source: CGImageSource, size: Int, longerSide: Int) -> CGImage? {
        func make(fromPreview: Bool) -> CGImage? {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailWithTransform: true,
                fromPreview ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        let wanted = longerSide > 0 ? min(size, longerSide) : size
        if let preview = make(fromPreview: true), max(preview.width, preview.height) * 4 >= wanted * 3 { return preview }
        return make(fromPreview: false)
    }

    // MARK: Judging

    /// Vision's feature print of the thumbnail, at the pinned revision.
    static func featurePrint(_ thumbnail: CGImage) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = ImageAnalysis.revision
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: thumbnail, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil, let print = request.results?.first else { return nil }
        switch print.elementType {
        case .float:
            return print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        case .double:
            return print.data.withUnsafeBytes { $0.bindMemory(to: Double.self).map { Float($0) } }
        default:
            return nil
        }
    }

    /// How well the faces in it came out, on average; nil when it has none.
    static func faceQuality(_ handler: VNImageRequestHandler) -> Double? {
        let request = VNDetectFaceCaptureQualityRequest()
        request.revision = ImageAnalysis.faceQualityRevision
        guard (try? handler.perform([request])) != nil else { return nil }
        let qualities = (request.results ?? []).compactMap { $0.faceCaptureQuality.map(Double.init) }
        return qualities.isEmpty ? nil : qualities.reduce(0, +) / Double(qualities.count)
    }

    /// How good it looks, and whether it's a picture of something useful rather than a moment: only macOS 15 and later
    /// can say.
    static func looks(_ handler: VNImageRequestHandler) -> (Double?, Bool?) {
        guard #available(macOS 15.0, *) else { return (nil, nil) }
        let request = VNCalculateImageAestheticsScoresRequest()
        guard (try? handler.perform([request])) != nil, let scores = request.results?.first else { return (nil, nil) }
        return (Double(scores.overallScore), scores.isUtility)
    }

    /// How sharp it is: the variance of the Laplacian of the thumbnail in grey, over the variance of the grey itself.
    /// A blurred or shaken picture has soft edges, so little changes from one pixel to the next; dividing by how much
    /// the picture varies at all means a brighter or more contrasty copy doesn't count as sharper.
    static func sharpness(_ thumbnail: CGImage) -> Double {
        guard let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 8, colorSpace: CGColorSpaceCreateDeviceGray(),
                                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)),
              var grey = try? vImage_Buffer(cgImage: thumbnail, format: format) else { return 0 }
        defer { grey.free() }
        let width = Int(grey.width), height = Int(grey.height)
        guard width >= 3, height >= 3,
              var levels = try? vImage_Buffer(width: width, height: height, bitsPerPixel: 32) else { return 0 }
        defer { levels.free() }
        guard var edges = try? vImage_Buffer(width: width, height: height, bitsPerPixel: 32) else { return 0 }
        defer { edges.free() }
        guard vImageConvert_Planar8toPlanarF(&grey, &levels, 1, 0, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
            return 0
        }
        let laplacian: [Float] = [0, 1, 0, 1, -4, 1, 0, 1, 0]
        guard vImageConvolve_PlanarF(&levels, &edges, nil, 0, 0, laplacian, 3, 3, 0,
                                     vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return 0 }
        let contrast = variance(levels), detail = variance(edges)
        return contrast > 1e-6 ? detail / contrast : 0
    }

    /// The variance of a picture's values, row by row as rows may be padded, leaving out the border, which the
    /// convolution made up.
    static func variance(_ buffer: vImage_Buffer) -> Double {
        let width = Int(buffer.width), height = Int(buffer.height)
        var sum = 0.0, squares = 0.0
        for row in 1 ..< height - 1 {
            let line = buffer.data.advanced(by: row * buffer.rowBytes).assumingMemoryBound(to: Float.self) + 1
            var mean: Float = 0, meanSquare: Float = 0
            vDSP_meanv(line, 1, &mean, vDSP_Length(width - 2))
            vDSP_measqv(line, 1, &meanSquare, vDSP_Length(width - 2))
            sum += Double(mean)
            squares += Double(meanSquare)
        }
        let rows = Double(height - 2)
        let mean = sum / rows
        return max(0, squares / rows - mean * mean)
    }

    /// When it was taken, if the camera wrote it down: with its time zone where it says, else as the clock read here.
    static func taken(_ properties: [CFString: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            if let date = formatter.date(from: text + offset) { return date }
        }
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }
}

/// Lets the Helper in, and leaves soon after the Helper lets go, so its memory goes back to the Mac. Not if the Helper
/// has come back in the meantime: leaving then would cut off what it has just asked for.
final class ImagingListener: NSObject, NSXPCListenerDelegate {
    private let imaging = Imaging()
    /// How many connections the Helper holds.
    private let held = OSAllocatedUnfairLock(initialState: 0)

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImagingWire.interface()
        connection.exportedObject = imaging
        held.withLock { $0 += 1 }
        connection.invalidationHandler = { [held] in
            held.withLock { $0 -= 1 }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if held.withLock({ $0 == 0 }) { exit(0) }
            }
        }
        connection.resume()
        return true
    }
}
