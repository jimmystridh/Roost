import AppKit
import ImageIO

@MainActor
final class ImageLoader {
    static let shared = ImageLoader()

    private let memory = NSCache<NSString, CGImage>()
    private let session: URLSession

    private init() {
        memory.totalCostLimit = 300 << 20
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 800 << 20)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: configuration)
    }

    func cached(_ url: URL, maxPixels: Int) -> CGImage? { memory.object(forKey: key(url, maxPixels)) }

    func image(_ url: URL, maxPixels: Int) async -> CGImage? {
        if let hit = cached(url, maxPixels: maxPixels) { return hit }
        guard let (data, _) = try? await session.data(from: url), let image = await Self.decode(data, maxPixels) else { return nil }
        memory.setObject(image, forKey: key(url, maxPixels), cost: image.bytesPerRow * image.height)
        return image
    }

    private func key(_ url: URL, _ maxPixels: Int) -> NSString { "\(maxPixels) \(url.absoluteString)" as NSString }

    private nonisolated static func decode(_ data: Data, _ maxPixels: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }
}

extension URL {
    /// X serves each picture in several sizes, chosen by the `name` query item.
    func twimg(_ size: String) -> URL {
        guard host() == "pbs.twimg.com", !path().hasPrefix("/profile_images"), !path().hasPrefix("/card_img") else { return self }
        return appending(queryItems: [URLQueryItem(name: "name", value: size)])
    }

    var largeAvatar: URL { URL(string: absoluteString.replacingOccurrences(of: "_normal.", with: "_x96.")) ?? self }
}

final class ImageLayer: CALayer {
    private var request: Task<Void, Never>?
    private var url: URL?

    override init() {
        super.init()
        contentsGravity = .resizeAspectFill
        masksToBounds = true
        cornerCurve = .continuous
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    override func action(forKey event: String) -> CAAction? { nil }

    @MainActor
    func show(_ url: URL?, maxPixels: Int) {
        guard url != self.url else { return }
        self.url = url
        request?.cancel()
        contents = url.flatMap { ImageLoader.shared.cached($0, maxPixels: maxPixels) }
        guard let url, contents == nil else { return }
        request = Task { @MainActor [weak self] in
            let image = await ImageLoader.shared.image(url, maxPixels: maxPixels)
            guard let self, self.url == url else { return }
            guard let image else { return self.url = nil }
            self.contents = image
        }
    }
}
