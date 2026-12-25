import CryptoKit
import Foundation
import ImageIO
import UIKit

struct Post: Decodable {
  struct Project: Decodable, Identifiable { let id, name: String }
  struct Screen: Decodable, Identifiable {
    let id, name, caption, change: String
    var hash: String
    var width, height: Int
    var version: Int? = nil
    var versionID: String?
    var parentVersionID: String?
    var revision: Int?
    var changed = false
    var stem: String { String(name.dropLast(4)) }
  }
  var mapOverview = false
  let schema: Int
  let author: String?
  var speaker: String { author ?? "エージェント" }
  var project: Project
  let branch: String?
  var projectLabel: String {
    guard let branch, !branch.isEmpty else { return project.name }
    return project.name + " / " + branch
  }
  var session, round, token: String
  let title, message, created: String
  var images: [Screen]
  struct CandidateSet: Decodable {
    let id, title, layout: String
    let members: [String]
  }
  var removed: [String] = []
  var groups: [CandidateSet]? = nil
  var diagram: PostDiagram? = nil
  var thread: String { project.id + "/" + session }
  var key: String { thread + "/" + round }
}

struct MapReceipt: Codable, Equatable {
  let id, kind: String
  let part, total: Int
  static func parse(_ files: [String: Data]) -> Self? {
    guard let bytes = files["note.txt"],
      let line = String(data: bytes, encoding: .utf8)?.split(separator: "\n").first,
      line.hasPrefix("DFMAP1 ")
    else { return nil }
    return try? JSONDecoder().decode(Self.self, from: Data(line.dropFirst(7).utf8))
  }
}
struct Message: Codable, Identifiable, Equatable {
  let schema: Int
  let id, token, screen, created: String
  let files: [String: String]
  var map: MapReceipt? = nil
  var legacy: Bool { id.hasPrefix("files-") }
}

struct Turn: Identifiable {
  let root: URL
  let post: Post
  let seen: Bool
  let messages: [Message]
  var replies: Set<String> { Set(messages.map(\.screen)) }
  let replyVersion: String
  var id: String { post.key }
  var directory: URL { root.appending(path: post.session).appending(path: post.round) }
  var unread: Bool { !post.images.isEmpty && !seen && replies.isEmpty }
}

struct TimelineItem: Identifiable {
  let turn: Turn
  let message: Message?
  var preview: String {
    guard let message else {
      return turn.post.speaker + " · "
        + (turn.post.message.isEmpty ? (turn.post.images.first?.caption ?? "") : turn.post.message)
    }
    if message.map?.kind == "overview" { return "あなた · マップ全体図" }
    let kind =
      message.files["ink.png"] != nil ? "画像" : message.files["note.txt"] != nil ? "メモ" : "音声"
    let caption = turn.post.images.first { $0.id == message.screen }?.caption ?? message.screen
    return "あなた · " + kind + "「" + caption + "」"
  }
  var postID: String { turn.id + "/post" }
  var id: String { message.map { turn.id + "/" + $0.id } ?? postID }
  var created: String {
    guard let message, !message.created.isEmpty else { return turn.post.created }
    return max(turn.post.created, message.created)
  }
  static func history(_ turns: [Turn]) -> [TimelineItem] {
    turns.flatMap { turn in
      [TimelineItem(turn: turn, message: nil)]
        + turn.messages.map { TimelineItem(turn: turn, message: $0) }
    }.sorted { a, b in
      if a.created != b.created { return a.created < b.created }
      if (a.message == nil) != (b.message == nil) { return a.message == nil }
      return a.id.localizedStandardCompare(b.id) == .orderedAscending
    }
  }
}

struct Picture: Identifiable {
  let turn: Turn
  let screen: Post.Screen
  var message: Message? = nil
  var id: String { turn.id + "/" + screen.id + "/" + (message?.id ?? "post") }
  func url(_ filename: String) -> URL { turn.directory.appending(path: filename) }
}

struct Attachment {
  let original: Data
  let annotation: Data?
  let text: String
  let audio: Data?
}

enum ExchangeError: LocalizedError {
  case unavailable, invalid, conflict
  var errorDescription: String? {
    switch self {
    case .unavailable: "接続先を開けません。Tailscale と接続設定を確認してください。"
    case .invalid: "投稿のファイルが不足しているか、形式に問題があります。"
    case .conflict: "別の端末で更新されています。投稿を開き直してください。"
    }
  }
}

// Keep file-provider work off the main actor. Each operation holds its own scope.
actor Exchange {
  private let fm = FileManager.default

  private func access<T>(_ root: URL, _ body: () throws -> T) rethrows -> T {
    let scoped = root.startAccessingSecurityScopedResource()
    defer { if scoped { root.stopAccessingSecurityScopedResource() } }
    return try body()
  }

  private func children(_ dir: URL) throws -> [URL] {
    try fm.contentsOfDirectory(
      at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
      options: [.skipsHiddenFiles])
  }

  private func folder(_ url: URL) -> Bool {
    guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
      return false
    }
    return v.isDirectory == true && v.isSymbolicLink != true
  }

  private func read(_ url: URL) throws -> Data {
    let attributes = try url.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
      (attributes.fileSize ?? 0) <= 48 * 1024 * 1024
    else { throw ExchangeError.invalid }
    var error: NSError?
    var result: Result<Data, Error>?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { source in
      result = Result { try Data(contentsOf: source) }
    }
    if let error { throw error }
    guard let result else { throw ExchangeError.unavailable }
    return try result.get()
  }

  private func write(_ data: Data, _ url: URL) throws {
    var coordinationError: NSError?
    var failure: Error?
    NSFileCoordinator().coordinate(
      writingItemAt: url, options: .forReplacing, error: &coordinationError
    ) { target in
      do { try data.write(to: target, options: .atomic) } catch { failure = error }
    }
    if let error = failure ?? coordinationError { throw error }
    guard try read(url) == data else { throw ExchangeError.unavailable }
  }

  private func manifest(_ directory: URL) throws -> Post {
    guard folder(directory), folder(directory.deletingLastPathComponent()) else {
      throw ExchangeError.invalid
    }
    let raw = try read(directory.appending(path: "round.json"))
    var post = try JSONDecoder().decode(Post.self, from: raw)
    let session = directory.deletingLastPathComponent()
    if post.round.isEmpty { post.round = directory.lastPathComponent }
    if post.session.isEmpty { post.session = session.lastPathComponent }
    if post.project.id.isEmpty {
      let root = session.deletingLastPathComponent()
      post.project = .init(id: digest(Data(root.absoluteString.utf8)), name: root.lastPathComponent)
    }
    if post.token.isEmpty { post.token = digest(raw) }
    for i in post.images.indices {
      var image = post.images[i]
      guard image.width == 0 || image.height == 0 || image.hash.isEmpty else { continue }
      let bytes = try read(directory.appending(path: image.name))
      guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
        CGImageSourceGetType(source) as String? == "public.png",
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let w = props[kCGImagePropertyPixelWidth] as? Int,
        let h = props[kCGImagePropertyPixelHeight] as? Int,
        image.width == 0 || image.width == w, image.height == 0 || image.height == h
      else { throw ExchangeError.invalid }
      let computed = digest(bytes)
      guard image.hash.isEmpty || image.hash == computed else { throw ExchangeError.conflict }
      image.width = w
      image.height = h
      image.hash = computed
      post.images[i] = image
    }
    guard post.schema == 1, post.round == directory.lastPathComponent,
      post.session == directory.deletingLastPathComponent().lastPathComponent,
      post.round.range(of: #"^r[0-9]{3,}$"#, options: .regularExpression) != nil,
      !post.images.isEmpty || !post.message.isEmpty, !post.token.isEmpty, !post.project.id.isEmpty,
      Set(post.images.map(\.id)).count == post.images.count,
      post.images.allSatisfy({ image in
        image.width > 0 && image.height > 0 && image.width <= 24_000_000 / image.height
      })
    else { throw ExchangeError.invalid }
    return post
  }

  func openings(_ root: URL, add: Opening? = nil) async throws -> [Opening] {
    if let add, !add.valid { throw ExchangeError.invalid }
    if !root.isFileURL { return try await SyncClient.openings(root, add: add) }
    return try access(root) {
      let dir = root.appending(path: ".threads")
      if !fm.fileExists(atPath: dir.path) {
        guard add != nil else { return [] }
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      }
      guard folder(dir) else { throw ExchangeError.invalid }
      if let add {
        let file = dir.appending(component: add.target + ".json")
        if fm.fileExists(atPath: file.path) {
          let old = try JSONDecoder().decode(Opening.self, from: read(file))
          guard old.project == add.project && old.title == add.title && old.target == add.target
          else { throw ExchangeError.conflict }
        } else {
          try write(JSONEncoder().encode(add), file)
        }
        return []
      }
      return try children(dir).compactMap { url in
        guard url.pathExtension == "json",
          let o = try? JSONDecoder().decode(Opening.self, from: read(url)), o.valid,
          url.lastPathComponent == o.target + ".json"
        else { return nil }
        return o
      }
    }
  }

  func scan(_ root: URL) async throws -> (turns: [Turn], skipped: Int) {
    if !root.isFileURL { return try await SyncClient.scan(root) }
    return try access(root) {
      var turns: [Turn] = []
      var skipped = 0
      for session in try children(root) where folder(session) {
        for directory in try children(session)
        where folder(directory) && directory.lastPathComponent.hasPrefix("r") {
          do {
            let post = try manifest(directory)
            let files = try children(directory)
            let names = Set(files.map(\.lastPathComponent))
            guard post.images.allSatisfy({ names.contains($0.name) }) else {
              throw ExchangeError.invalid
            }
            let seen =
              names.contains("seen.txt")
              && ((try? read(directory.appending(path: "seen.txt"))) == Data(post.token.utf8))
            var messages = post.images.compactMap { image -> Message? in
              let files = ["ink.png": "_annotated.png", "note.txt": ".txt", "voice.m4a": ".m4a"]
                .filter { names.contains(image.stem + $0.value) }
              guard !files.isEmpty else { return nil }
              return Message(
                schema: 1, id: "files-" + image.id, token: post.token, screen: image.id,
                created: "", files: files)
            }
            let rootDir = directory.appending(path: "messages")
            if folder(rootDir) {
              for dir in try children(rootDir) where folder(dir) {
                do {
                  let msg = try JSONDecoder().decode(
                    Message.self, from: read(dir.appending(path: "message.json")))
                  guard msg.schema == 1, let uuid = UUID(uuidString: msg.id),
                    uuid.uuidString.lowercased() == msg.id, msg.id == dir.lastPathComponent,
                    msg.token == post.token, post.images.contains(where: { $0.id == msg.screen }),
                    !msg.files.isEmpty,
                    Set(msg.files.keys).isSubset(of: ["ink.png", "note.txt", "voice.m4a"]),
                    msg.files.keys.allSatisfy({
                      fm.fileExists(atPath: dir.appending(path: $0).path)
                    })
                  else { throw ExchangeError.invalid }
                  messages.append(msg)
                } catch { skipped += 1 }
              }
            }
            messages.sort { ($0.created, $0.id) < ($1.created, $1.id) }
            let version = try files.filter {
              $0.lastPathComponent.hasSuffix("_annotated.png")
                || ["txt", "m4a"].contains($0.pathExtension)
            }.map { url in
              let fields = try url.resourceValues(forKeys: [
                .contentModificationDateKey, .fileSizeKey,
              ])
              return url.lastPathComponent
                + String(fields.contentModificationDate?.timeIntervalSince1970 ?? 0)
                + String(fields.fileSize ?? 0)
            }.sorted().joined()
            turns.append(
              Turn(
                root: root, post: post, seen: seen, messages: messages,
                replyVersion: version))
          } catch { skipped += 1 }
        }
      }
      return (turns.sorted { $0.post.created > $1.post.created }, skipped)
    }
  }

  private func verify(_ item: Picture) throws {
    let current = try manifest(item.turn.directory)
    guard current.token == item.turn.post.token, current.key == item.turn.id,
      current.images.contains(where: {
        $0.id == item.screen.id && $0.name == item.screen.name && $0.hash == item.screen.hash
      })
    else { throw ExchangeError.conflict }
  }

  func open(_ item: Picture) async throws -> Attachment {
    if !item.turn.root.isFileURL { return try await SyncClient.open(item) }
    return try openFile(item)
  }
  private func openFile(_ item: Picture) throws -> Attachment {
    try access(item.turn.root) {
      try verify(item)
      let original = try read(item.url(item.screen.name))
      guard
        SHA256.hash(data: original).map({ String(format: "%02x", $0) }).joined() == item.screen.hash
      else { throw ExchangeError.conflict }
      return try Attachment(
        original: original, annotation: part(item, "ink.png"),
        text: String(decoding: part(item, "note.txt") ?? Data(), as: UTF8.self),
        audio: part(item, "voice.m4a"))
    }
  }

  private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private func part(_ item: Picture, _ name: String) throws -> Data? {
    guard let message = item.message, let value = message.files[name] else { return nil }
    if message.legacy { return try read(item.url(item.screen.stem + value)) }
    let root = item.url("messages")
    let dir = root.appending(path: message.id)
    guard folder(root), folder(dir) else { throw ExchangeError.invalid }
    let data = try read(dir.appending(path: name))
    guard digest(data) == value else { throw ExchangeError.invalid }
    return data
  }

  func seen(_ item: Picture) throws {
    guard item.turn.root.isFileURL else { return }
    try access(item.turn.root) {
      try verify(item)
      try write(Data(item.turn.post.token.utf8), item.url("seen.txt"))
    }
  }

  func save(
    _ item: Picture, baseline: Attachment, ink: Data?, text: String?, audio: Data?,
    id: UUID = UUID()
  ) async throws {
    var files = [String: Data]()
    files["ink.png"] = ink
    if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      files["note.txt"] = Data(text.utf8)
    }
    files["voice.m4a"] = audio
    guard !files.isEmpty else { throw ExchangeError.invalid }
    guard digest(baseline.original) == item.screen.hash else { throw ExchangeError.conflict }
    if !item.turn.root.isFileURL {
      return try await SyncClient.send(item, id: id, files: files)
    }
    try access(item.turn.root) {
      guard try openFile(item).original == baseline.original else { throw ExchangeError.conflict }
      let root = item.url("messages")
      let key = id.uuidString.lowercased()
      let dir = root.appending(path: key)
      for path in [root, dir] {
        if !fm.fileExists(atPath: path.path) {
          try fm.createDirectory(at: path, withIntermediateDirectories: false)
        }
        guard folder(path) else { throw ExchangeError.invalid }
      }
      let receipt = dir.appending(path: "message.json")
      let hashes = files.mapValues(digest)
      if fm.fileExists(atPath: receipt.path) {
        let prior = try JSONDecoder().decode(Message.self, from: read(receipt))
        guard prior.id == key, prior.token == item.turn.post.token, prior.screen == item.screen.id,
          prior.files == hashes
        else { throw ExchangeError.conflict }
        for (name, data) in files {
          guard try read(dir.appending(path: name)) == data else { throw ExchangeError.conflict }
        }
        return
      }
      for (name, data) in files { try write(data, dir.appending(path: name)) }
      try verify(item)
      let message = Message(
        schema: 1, id: key, token: item.turn.post.token, screen: item.screen.id,
        created: Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
        files: hashes, map: MapReceipt.parse(files))
      try write(JSONEncoder().encode(message), receipt)
    }
  }

  func summary(_ item: Picture) async throws -> (text: String, audio: Bool) {
    if !item.turn.root.isFileURL {
      let text = try await SyncClient.attachment(item, "note.txt")
      return (
        String(decoding: text ?? Data(), as: UTF8.self), item.message?.files["voice.m4a"] != nil
      )
    }
    return try access(item.turn.root) {
      (
        String(decoding: try part(item, "note.txt") ?? Data(), as: UTF8.self),
        item.message?.files["voice.m4a"] != nil
      )
    }
  }

  private let previews: NSCache<NSString, CGImage> = {
    let cache = NSCache<NSString, CGImage>()
    cache.totalCostLimit = 12 * 1024 * 1024
    cache.countLimit = 24
    return cache
  }()

  static func downsample(_ source: CGImageSource?) throws -> CGImage {
    guard let source,
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 620,
          kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    else { throw ExchangeError.invalid }
    return image
  }

  func thumbnail(_ item: Picture) async throws -> CGImage {
    try Task.checkCancellation()
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    if item.turn.root.isFileURL {
      // Manual Markup can overwrite a folder image without changing its manifest.
      return try access(item.turn.root) {
        let bytes = try part(item, "ink.png") ?? read(item.url(item.screen.name))
        return try Self.downsample(CGImageSourceCreateWithData(bytes as CFData, options))
      }
    }
    let digest = item.message?.files["ink.png"] ?? item.screen.hash
    let key = (item.turn.root.absoluteString + "/" + digest) as NSString
    if let hit = previews.object(forKey: key) { return hit }
    let file = try await SyncClient.previewFile(item, expected: digest)
    defer { try? fm.removeItem(at: file) }
    try Task.checkCancellation()
    let image = try Self.downsample(CGImageSourceCreateWithURL(file as CFURL, options))
    previews.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }
}

extension Turn {
  // Do not show half a drawing in the timeline when polling races a send.
  static func completed(_ turns: [Turn]) -> [Turn] {
    var batches = [String: [MapReceipt]]()
    for turn in turns {
      for part in turn.messages.compactMap(\.map) {
        batches[turn.post.thread + "/" + part.id, default: []].append(part)
      }
    }
    let ready = Set(
      batches.compactMap { key, parts -> String? in
        guard
          parts.allSatisfy({ $0.total == parts.count && $0.part >= 0 && $0.part < parts.count }),
          Set(parts.map(\.part)).count == parts.count,
          parts.contains(where: { $0.kind == "overview" && $0.part == parts.count - 1 })
        else { return nil }
        return key
      })
    return turns.map { turn in
      let messages = turn.messages.filter { message in
        guard let map = message.map else { return true }
        return ready.contains(turn.post.thread + "/" + map.id)
      }
      return Turn(
        root: turn.root, post: turn.post, seen: turn.seen, messages: messages,
        replyVersion: turn.replyVersion)
    }
  }
}
