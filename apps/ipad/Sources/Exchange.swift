import CryptoKit
import Foundation
import ImageIO
import UIKit

struct Post: Decodable {
  struct Project: Decodable { let id, name: String }
  struct Screen: Decodable, Identifiable {
    let id, name, caption, change, hash: String
    let width, height: Int
    var stem: String { String(name.dropLast(4)) }
  }
  let schema: Int
  let project: Project
  let session, round, token, title, message, created: String
  let images: [Screen]
  var thread: String { project.id + "/" + session }
  var key: String { thread + "/" + round }
}

struct Turn: Identifiable {
  let root: URL
  let post: Post
  let seen: Bool
  let replies: Set<String>
  let replyVersion: String
  var id: String { post.key }
  var directory: URL { root.appending(path: post.session).appending(path: post.round) }
  var unread: Bool { !seen && replies.isEmpty }
}

struct Picture: Identifiable {
  let turn: Turn
  let screen: Post.Screen
  var id: String { turn.id + "/" + screen.id }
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
    case .unavailable: "共有フォルダを開けません。Tailscale と「ファイル」の接続を確認してください。"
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
    let post = try JSONDecoder().decode(
      Post.self, from: read(directory.appending(path: "round.json")))
    guard post.schema == 1, post.round == directory.lastPathComponent,
      post.session == directory.deletingLastPathComponent().lastPathComponent,
      post.round.range(of: #"^r[0-9]{3,}$"#, options: .regularExpression) != nil,
      !post.images.isEmpty, !post.token.isEmpty, !post.project.id.isEmpty,
      Set(post.images.map(\.id)).count == post.images.count,
      post.images.allSatisfy({ image in
        image.name.range(
          of: #"^[1-9][0-9]*[a-z]?-[a-z0-9][a-z0-9_-]*\.png$"#, options: .regularExpression) != nil
          && image.width > 0 && image.height > 0 && image.width <= 24_000_000 / image.height
      })
    else { throw ExchangeError.invalid }
    return post
  }

  func scan(_ root: URL) throws -> (turns: [Turn], skipped: Int) {
    try access(root) {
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
            let replies = post.images.filter { image in
              ["_annotated.png", ".txt", ".m4a"].contains { names.contains(image.stem + $0) }
            }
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
                root: root, post: post, seen: seen, replies: Set(replies.map(\.id)),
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

  func open(_ item: Picture) throws -> Attachment {
    try access(item.turn.root) {
      try verify(item)
      let original = try read(item.url(item.screen.name))
      guard
        SHA256.hash(data: original).map({ String(format: "%02x", $0) }).joined() == item.screen.hash
      else { throw ExchangeError.conflict }
      let names = Set(try children(item.turn.directory).map(\.lastPathComponent))
      func optional(_ suffix: String) throws -> Data? {
        let name = item.screen.stem + suffix
        return names.contains(name) ? try read(item.url(name)) : nil
      }
      return try Attachment(
        original: original, annotation: optional("_annotated.png"),
        text: String(decoding: optional(".txt") ?? Data(), as: UTF8.self), audio: optional(".m4a"))
    }
  }

  func seen(_ item: Picture) throws {
    try access(item.turn.root) {
      try verify(item)
      try write(Data(item.turn.post.token.utf8), item.url("seen.txt"))
    }
  }

  func save(_ item: Picture, baseline: Attachment, ink: Data?, text: String?, audio: Data?) throws {
    try access(item.turn.root) {
      let latest = try open(item)
      let parts: [(String, Data?, Data?, Data?)] = [
        ("_annotated.png", ink, baseline.annotation, latest.annotation),
        (".txt", text.map { Data($0.utf8) }, Data(baseline.text.utf8), Data(latest.text.utf8)),
        (".m4a", audio, baseline.audio, latest.audio),
      ]
      for (_, new, before, now) in parts where new != nil && before != now && new != now {
        throw ExchangeError.conflict
      }
      for (suffix, new, _, now) in parts {
        guard let new, new != now else { continue }
        try write(new, item.url(item.screen.stem + suffix))
      }
    }
  }

  func summary(_ item: Picture) throws -> (text: String, audio: Bool) {
    try access(item.turn.root) {
      let base = item.screen.stem
      let note = item.url(base + ".txt")
      let text =
        fm.fileExists(atPath: note.path) ? String(decoding: try read(note), as: UTF8.self) : ""
      return (text, fm.fileExists(atPath: item.url(base + ".m4a").path))
    }
  }

  func thumbnail(_ item: Picture) throws -> Data {
    try access(item.turn.root) {
      let annotated =
        item.turn.replies.contains(item.screen.id)
        && fm.fileExists(atPath: item.url(item.screen.stem + "_annotated.png").path)
      let data = try read(
        item.url(annotated ? item.screen.stem + "_annotated.png" : item.screen.name))
      guard let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 620,
          ] as CFDictionary), let small = UIImage(cgImage: image).pngData()
      else { throw ExchangeError.invalid }
      return small
    }
  }
}
