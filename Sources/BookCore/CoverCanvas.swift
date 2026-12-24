import Foundation

public enum CoverCanvasRatio: String, CaseIterable, Hashable, Codable, Sendable {
    case portrait, book, tall, square
    public var label: String {
        switch self {
        case .portrait: "2 : 3"
        case .book: "3 : 4"
        case .tall: "5 : 8"
        case .square: "1 : 1"
        }
    }
    public var ratio: Double {
        switch self {
        case .portrait: 2.0 / 3
        case .book: 3.0 / 4
        case .tall: 5.0 / 8
        case .square: 1
        }
    }
}

public enum CoverCanvasColor: String, CaseIterable, Hashable, Codable, Sendable {
    case ink, paper, white, green, blue, red, gold
    public var label: String {
        switch self {
        case .ink: "墨黑"
        case .paper: "暖纸"
        case .white: "纯白"
        case .green: "松绿"
        case .blue: "深蓝"
        case .red: "朱红"
        case .gold: "淡金"
        }
    }
    public var rgb: UInt32 {
        switch self {
        case .ink: 0x252827
        case .paper: 0xF2E8D6
        case .white: 0xFFFFFF
        case .green: 0x23483D
        case .blue: 0x24364D
        case .red: 0x813D38
        case .gold: 0xD6BA7D
        }
    }
}

public enum CoverTextAlignment: String, CaseIterable, Hashable, Codable, Sendable {
    case left, center, right
    public var label: String {
        switch self {
        case .left: "左"
        case .center: "中"
        case .right: "右"
        }
    }
}

public struct CoverLayerRectangle: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
}

/// Normalized text box; position represents the fraction of available travel.
/// The rectangle always stays inside the canvas, including after resizing.
public struct CoverTextLayer: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var binding:BibliographicField?
    public var text: String
    public var color: CoverCanvasColor = .white
    public var horizontal = 0.5
    public var vertical = 0.5
    public var width = 0.84
    public var height = 0.20
    public var fontScale = 0.075
    public var bold = false
    public var serif = true
    public var alignment: CoverTextAlignment = .center
    public var visible = true

    public init(text: String) {
        self.id = UUID()
        self.text = text
    }

    public func rectangle() throws -> CoverLayerRectangle {
        guard width.isFinite, height.isFinite, horizontal.isFinite, vertical.isFinite,
              (0.15...1).contains(width), (0.06...0.8).contains(height),
              (0...1).contains(horizontal), (0...1).contains(vertical) else {
            throw BookError.invalid("cover layer bounds")
        }
        return .init(x: horizontal * (1 - width), y: vertical * (1 - height), width: width, height: height)
    }

    public func validate() throws {
        _ = try rectangle()
        guard fontScale.isFinite, (0.025...0.16).contains(fontScale),
              text.count <= 256, text.utf8.count <= 4096,
              !text.contains("\0"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BookError.invalid("cover layer text")
        }
    }

    public func duplicated() -> Self {
        var result = Self(text: text)
        result.color = color; result.horizontal = horizontal; result.vertical = vertical
        result.width = width; result.height = height; result.fontScale = fontScale
        result.bold = bold; result.serif = serif; result.alignment = alignment; result.visible = visible
        return result
    }
}

/// Editable composition. The accepted raster remains the existing EPUB coverImage.
public struct CoverCanvas: Hashable, Codable, Sendable {
    public static let layerLimit = 8
    public var ratio: CoverCanvasRatio = .portrait
    public var background: CoverCanvasColor = .green
    public var usesPhoto = false
    public var shade = 0.35
    public var layers: [CoverTextLayer] = []

    public init(title: String, author: String, usesPhoto: Bool = false) {
        self.usesPhoto = usesPhoto
        var heading = CoverTextLayer(text: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "书名" : String(title.prefix(256)))
        heading.binding = .title
        heading.vertical = 0.27; heading.height = 0.38; heading.fontScale = 0.115; heading.bold = true
        layers = [heading]
        if !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var writer = CoverTextLayer(text: String(author.prefix(256)))
            writer.binding = .author
            writer.vertical = 0.76; writer.height = 0.12; writer.fontScale = 0.048
            layers.append(writer)
        }
    }

    public func validate() throws {
        guard layers.count <= Self.layerLimit, Set(layers.map(\.id)).count == layers.count,
              shade.isFinite, (0...0.85).contains(shade) else { throw BookError.invalid("cover canvas") }
        for layer in layers { try layer.validate() }
    }

    public mutating func translate(_ id: UUID, dx: Double, dy: Double) throws {
        guard dx.isFinite, dy.isFinite, let index = layers.firstIndex(where: { $0.id == id }) else {
            throw BookError.invalid("cover layer position")
        }
        let layer = layers[index], rect = try layer.rectangle()
        if layer.width < 1 {
            layers[index].horizontal = max(0, min(1, (rect.x + dx) / (1 - layer.width)))
        }
        layers[index].vertical = max(0, min(1, (rect.y + dy) / (1 - layer.height)))
    }
}


/// Optional, project-local source of an accepted raster. It is excluded from
/// reusable templates and EPUB rendering; binary assets use the existing CAS.
public struct SavedCoverComposition: Codable, Sendable {
    public let canvas: CoverCanvas
    public let backgroundImage: Data?
    public let rasterDigest: String

    public init(canvas: CoverCanvas, backgroundImage: Data?, raster: Data) throws {
        self.canvas = canvas
        self.backgroundImage = backgroundImage
        self.rasterDigest = ContentDigest.sha256(raster)
        try validate(raster: raster)
    }

    public func validate(raster: Data) throws {
        try canvas.validate()
        guard FrontPageRenderer.acceptsImage(raster), ContentDigest.sha256(raster) == rasterDigest,
              backgroundImage.map({ FrontPageRenderer.acceptsImage($0) }) ?? true,
              !canvas.usesPhoto || backgroundImage != nil else {
            throw BookError.invalid("saved cover composition")
        }
    }
}

extension BookDesign {
    /// Do not restore a stale composition after replacement or template application.
    public var restorableCoverComposition: SavedCoverComposition? {
        guard let savedCoverComposition, let coverImage,
              (try? savedCoverComposition.validate(raster: coverImage)) != nil else { return nil }
        return savedCoverComposition
    }

    public mutating func setCoverComposition(canvas: CoverCanvas, background: Data?, raster: Data) throws {
        let saved = try SavedCoverComposition(canvas: canvas, backgroundImage: background, raster: raster)
        coverImage = raster
        savedCoverComposition = saved
    }
}
