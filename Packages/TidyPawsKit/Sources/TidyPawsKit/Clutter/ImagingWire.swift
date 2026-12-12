import Accelerate
import Foundation

// How TidyPaws Helper asks its Imaging service about pictures. The service is sandboxed, with no network and no files
// of its own: it reads only the files the Helper hands it already open, so a picture made to trip up the code that
// decodes it can harm nothing but the service. Only open files and the values below, as JSON, cross over.

/// The service's name: the Helper finds it inside its own bundle, in Contents/XPCServices.
public enum ImagingNames {
    public static let service = "com.pugglesoft.TidyPaws.Imaging"
}

@objc(TidyImagingService) public protocol ImagingService {
    /// Looks at each picture in `files`, each open for reading, as an `ImagingRequest` asks, and replies with an
    /// `ImagingReply` holding one result for each file, in the same order.
    func describe(_ request: Data, files: [FileHandle], reply: @escaping @Sendable (Data) -> Void)
}

public enum ImagingWire {
    /// The service's interface, for both ends: a list of open files may cross in `describe`.
    public static func interface() -> NSXPCInterface {
        let interface = NSXPCInterface(with: ImagingService.self)
        let classes = NSSet(array: [NSArray.self, FileHandle.self]) as! Set<AnyHashable>
        interface.setClasses(classes, for: #selector(ImagingService.describe(_:files:reply:)), argumentIndex: 1,
                             ofReply: false)
        return interface
    }
}

/// What the Helper asks of the service for a batch of open files.
public struct ImagingRequest: Codable, Sendable, Equatable {
    /// The most files one request may hand over.
    public static let largestBatch = 32

    /// Each file's name, in the order of the files: a hint to what sort of picture it is. Nothing else of where the
    /// files are goes to the service.
    public var names: [String]
    /// The feature print revision to use: always `ImageAnalysis.revision`.
    public var revision: Int
    /// How big a thumbnail to look at, on its longer side.
    public var thumbnailSize: Int

    public init(names: [String], revision: Int = ImageAnalysis.revision,
                thumbnailSize: Int = ImageAnalysis.thumbnailSize) {
        self.names = names
        self.revision = revision
        self.thumbnailSize = thumbnailSize
    }
}

/// What the service made of one file.
public struct ImagingResult: Codable, Sendable, Equatable {
    public var analysis: ImageAnalysis?
    /// Why it couldn't be looked at, in words to show; nil when it could.
    public var error: String?

    public init(analysis: ImageAnalysis? = nil, error: String? = nil) {
        self.analysis = analysis
        self.error = error
    }
}

public struct ImagingReply: Codable, Sendable, Equatable {
    /// One for each file, in the order they were handed over.
    public var results: [ImagingResult]
    /// Why nothing could be looked at; nil when the files were.
    public var error: String?

    public init(results: [ImagingResult] = [], error: String? = nil) {
        self.results = results
        self.error = error
    }
}

/// What the Imaging service works out from one picture's 512-pixel thumbnail: what it shows, as Vision's feature print,
/// and what makes one of several alike the best to keep.
public struct ImageAnalysis: Codable, Sendable, Equatable {
    /// The feature print revision every print is made with. Prints from different revisions can't be compared, so the
    /// revision is kept with each one, and a new revision means working every print out again.
    public static let revision = 2
    /// The face capture quality revision, pinned so scores from different scans can be compared.
    public static let faceQualityRevision = 3
    /// How big the thumbnail is that's looked at, on its longer side.
    public static let thumbnailSize = 512

    /// The feature print revision it was made with.
    public var revision: Int
    /// Vision's feature print, scaled to a length of 1 and rounded to half precision, as it's kept.
    public var vector: [Float]
    /// How sharp it is: the variance of the Laplacian of its thumbnail in grey. Higher is sharper.
    public var sharpness: Double
    /// How well the faces in it came out, from 0 to 1, on average; nil when it has none.
    public var faceQuality: Double?
    /// How good it looks, from -1 to 1. Only macOS 15 and later can say.
    public var aesthetics: Double?
    /// Whether it's a picture of something useful rather than a moment, such as a screenshot or a receipt. Only macOS
    /// 15 and later can say.
    public var isUtility: Bool?
    /// The picture's own size, in pixels.
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// When it was taken, if the file says.
    public var taken: Date?

    public init(revision: Int = ImageAnalysis.revision, vector: [Float], sharpness: Double, faceQuality: Double? = nil,
                aesthetics: Double? = nil, isUtility: Bool? = nil, pixelWidth: Int, pixelHeight: Int,
                taken: Date? = nil) {
        self.revision = revision
        self.vector = Self.kept(vector)
        self.sharpness = sharpness
        self.faceQuality = faceQuality
        self.aesthetics = aesthetics
        self.isUtility = isUtility
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.taken = taken
    }

    public var pixels: Int { pixelWidth * pixelHeight }

    private enum CodingKeys: String, CodingKey {
        case revision, vector, sharpness, faceQuality, aesthetics, isUtility, pixelWidth, pixelHeight, taken
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        revision = try values.decode(Int.self, forKey: .revision)
        vector = Self.floats(halves: try values.decode(Data.self, forKey: .vector))
        sharpness = try values.decode(Double.self, forKey: .sharpness)
        faceQuality = try values.decodeIfPresent(Double.self, forKey: .faceQuality)
        aesthetics = try values.decodeIfPresent(Double.self, forKey: .aesthetics)
        isUtility = try values.decodeIfPresent(Bool.self, forKey: .isUtility)
        pixelWidth = try values.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try values.decode(Int.self, forKey: .pixelHeight)
        taken = try values.decodeIfPresent(Date.self, forKey: .taken)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(revision, forKey: .revision)
        try values.encode(Self.halves(vector), forKey: .vector)
        try values.encode(sharpness, forKey: .sharpness)
        try values.encodeIfPresent(faceQuality, forKey: .faceQuality)
        try values.encodeIfPresent(aesthetics, forKey: .aesthetics)
        try values.encodeIfPresent(isUtility, forKey: .isUtility)
        try values.encode(pixelWidth, forKey: .pixelWidth)
        try values.encode(pixelHeight, forKey: .pixelHeight)
        try values.encodeIfPresent(taken, forKey: .taken)
    }

    // MARK: Keeping vectors small

    /// A vector as it's kept: scaled to a length of 1, so the distance between two is easy to work out, then rounded to
    /// half precision, which halves what's kept and sent and moves distances by far less than a step of the control.
    /// Rounding again changes nothing, so what's compared is exactly what's kept.
    static func kept(_ vector: [Float]) -> [Float] {
        guard !vector.isEmpty else { return [] }
        var squares: Float = 0
        vDSP_svesq(vector, 1, &squares, vDSP_Length(vector.count))
        guard squares > 0, squares.isFinite else { return [] }
        var scale = 1 / squares.squareRoot()
        var scaled = [Float](repeating: 0, count: vector.count)
        vDSP_vsmul(vector, 1, &scale, &scaled, 1, vDSP_Length(vector.count))
        return floats(halves: halves(scaled))
    }

    /// Each value as a 16-bit float, little-endian.
    static func halves(_ values: [Float]) -> Data {
        guard !values.isEmpty else { return Data() }
        var output = Data(count: values.count * 2)
        values.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBytes { target in
                var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source.baseAddress!), height: 1,
                                         width: vImagePixelCount(values.count), rowBytes: values.count * 4)
                var to = vImage_Buffer(data: target.baseAddress!, height: 1, width: vImagePixelCount(values.count),
                                       rowBytes: values.count * 2)
                _ = vImageConvert_PlanarFtoPlanar16F(&from, &to, vImage_Flags(kvImageNoFlags))
            }
        }
        return output
    }

    static func floats(halves data: Data) -> [Float] {
        let count = data.count / 2
        guard count > 0 else { return [] }
        var output = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { source in
            output.withUnsafeMutableBufferPointer { target in
                var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source.baseAddress!), height: 1,
                                         width: vImagePixelCount(count), rowBytes: count * 2)
                var to = vImage_Buffer(data: target.baseAddress!, height: 1, width: vImagePixelCount(count),
                                       rowBytes: count * 4)
                _ = vImageConvert_Planar16FtoPlanarF(&from, &to, vImage_Flags(kvImageNoFlags))
            }
        }
        return output
    }
}
