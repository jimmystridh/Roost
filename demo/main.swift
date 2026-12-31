import Foundation
import ImageIO
import RoostCore

/// Fills an empty library with the invented bookmarks in `bookmarks.json`. Usage: RoostDemo <demo folder> <library folder>
private struct Demo: Decodable {
    struct Person: Decodable { var name, avatar: String }
    struct Page: Decodable { var url: URL, title, summary: String, image: String? }
    struct Quote: Decodable { var author: String, hoursAgo: Double, text: String }
    struct Post: Decodable {
        var author: String, hoursAgo: Double, text: String, likes: Int
        var image, video: String?, seconds: Double?, link: Page?, quote: Quote?
        var projects, share: [String]?, reading: String?, archived: Bool?, note: String?
    }

    var authors: [String: Person], projects: [String], bookmarks: [Post]
}

private struct Seeder {
    let demo: Demo
    let images: URL

    func image(_ name: String) -> URL { images.appending(path: "\(name).jpg") }

    func author(_ username: String) -> Author {
        let person = demo.authors[username]!
        return Author(username: username, name: person.name, avatarURL: image("avatar-\(person.avatar)"))
    }

    func date(hoursAgo: Double) -> Double { Date.now.timeIntervalSince1970 - hoursAgo * 3600 }

    func media(_ post: Demo.Post) -> [Media] {
        guard let name = post.image ?? post.video, let source = CGImageSourceCreateWithURL(image(name) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double else { return [] }
        var media = Media(kind: post.video == nil ? .photo : .video, url: image(name), width: width, height: height)
        media.durationMs = post.seconds.map { $0 * 1000 }
        return [media]
    }

    func link(_ page: Demo.Page) -> Link {
        var link = Link(url: page.url, display: page.url.host()!, title: page.title)
        link.summary = page.summary
        link.imageURL = page.image.map(image)
        return link
    }

    func bookmark(_ index: Int, _ post: Demo.Post) -> Bookmark {
        let quoted = post.quote.map { Bookmark(id: "demo-\(index)-quote", text: $0.text, createdAt: date(hoursAgo: $0.hoursAgo), author: author($0.author)) }
        return Bookmark(id: "demo-\(index)", text: post.text, createdAt: date(hoursAgo: post.hoursAgo), author: author(post.author), likes: post.likes,
                        media: media(post), links: post.link.map { [link($0)] } ?? [], quoted: quoted)
    }

    func fill(_ library: Library) throws {
        try library.append(demo.bookmarks.enumerated().map(bookmark), cursor: nil)
        let projects = Dictionary(uniqueKeysWithValues: demo.projects.map { ($0, library.createProject(named: $0)!.id) })
        for (index, post) in demo.bookmarks.enumerated() {
            library.curate(["demo-\(index)"]) { curation in
                curation.reading = post.reading == "done" ? .done : post.reading == nil ? .none : .queued
                curation.projects = Set((post.projects ?? []).map { projects[$0]! })
                curation.archived = post.archived ?? false
                curation.note = post.note ?? ""
                post.share?.forEach { curation.queueShare(with: $0) }
            }
        }
        if let error = library.writeError { throw error }
    }
}

let folders = CommandLine.arguments.dropFirst().map { URL(filePath: $0) }
guard folders.count == 2 else { fatalError("Usage: RoostDemo <demo folder> <library folder>") }
let library = try Library(directory: folders[1])
guard library.bookmarks.isEmpty else { fatalError("\(folders[1].path) already holds a library") }
private let demo = try JSONDecoder().decode(Demo.self, from: Data(contentsOf: folders[0].appending(path: "bookmarks.json")))
try Seeder(demo: demo, images: folders[0].appending(path: "images")).fill(library)
print("Added \(library.bookmarks.count) demo bookmarks to \(folders[1].path)")
