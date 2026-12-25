import CryptoKit
import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

struct SyncClient {
  struct Feed: Decodable {
    struct Entry: Decodable {
      let post: Post
      let messages: [Message]
    }
    var mapOverview: Bool?
    let turns: [Entry]
    let skipped: Int
  }
  struct Upload: Encodable {
    let message: Message
    let attachments: [String: Data]
  }
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 90
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.httpMaximumConnectionsPerHost = 3
    return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
  }()
  static var defaultURL: String {
    guard let host = Bundle.main.object(forInfoDictionaryKey: "SyncHost") as? String, !host.isEmpty
    else { return "" }
    return "http://" + host + ":8787"
  }
  static func endpoint(_ input: String) -> URL? {
    guard let c = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
      c.scheme == "http",
      c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
      ["", "/"].contains(c.path),
      let host = c.host?.lowercased(), let port = c.port, (1...65535).contains(port)
    else { return nil }
    #if DEBUG
      if host == "127.0.0.1" { return c.url }
    #endif
    guard host.range(of: #"^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$"#, options: .regularExpression) != nil
    else { return nil }
    return c.url
  }

  private static func request(_ url: URL, upload: (any Encodable)? = nil) async throws -> Data {
    var req = URLRequest(url: url)
    if let upload {
      req.httpMethod = "POST"
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try JSONEncoder().encode(upload)
    }
    let (data, response) = try await session.data(for: req)
    guard let http = response as? HTTPURLResponse else { throw ExchangeError.unavailable }
    if http.statusCode == 409 { throw ExchangeError.conflict }
    guard (200...201).contains(http.statusCode) else { throw SyncError(code: http.statusCode) }
    return data
  }

  static func openings(_ root: URL, add: Opening? = nil) async throws -> [Opening] {
    do {
      let data = try await request(root.appending(path: "v1/threads"), upload: add)
      return add == nil ? try JSONDecoder().decode([Opening].self, from: data) : []
    } catch let error as SyncError where error.code == 404 && add == nil { return [] }
  }

  static func projects(_ root: URL) async throws -> [Post.Project]? {
    struct Catalog: Decodable { let projects: [Post.Project] }
    do {
      let data = try await request(root.appending(path: "v1/projects"))
      let projects = try JSONDecoder().decode(Catalog.self, from: data).projects
      guard projects.allSatisfy({ UUID(uuidString: $0.id) != nil }),
        Set(projects.map(\.id)).count == projects.count
      else { throw ExchangeError.invalid }
      return projects
    } catch let error as SyncError where error.code == 404 {
      return nil  // The original one-project server has no catalog.
    }
  }

  static func scan(_ root: URL) async throws -> (turns: [Turn], skipped: Int) {
    let data = try await request(root.appending(path: "v1/timeline"))
    let feed = try JSONDecoder().decode(Feed.self, from: data)
    let turns = try feed.turns.map { entry in
      var post = entry.post
      post.mapOverview = feed.mapOverview == true
      guard post.schema == 1, !post.token.isEmpty,
        post.session.range(of: #"^[a-z0-9_-]+$"#, options: .regularExpression) != nil,
        post.round.range(of: #"^r[0-9]{3,}$"#, options: .regularExpression) != nil,
        Set(post.images.map(\.id)).count == post.images.count,
        post.images.allSatisfy({
          $0.height > 0 && $0.width > 0 && $0.width <= 24_000_000 / $0.height
            && !$0.name.contains("/") && $0.name.hasSuffix(".png")
        }),
        entry.messages.allSatisfy({
          $0.schema == 1 && UUID(uuidString: $0.id) != nil && $0.token == post.token
        })
      else { throw ExchangeError.invalid }
      return Turn(
        root: root, post: post, seen: false, messages: entry.messages, replyVersion: post.token)
    }
    return (turns, feed.skipped)
  }
  static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  // Stream to a temporary file. Only a small hash block and the downsampled
  // preview have to be resident, even when rapidly scrolling past large PNGs.
  static func previewFile(_ item: Picture, expected: String) async throws -> URL {
    var url = item.remoteURL
    if let message = item.message {
      url = url.appending(path: "messages").appending(component: message.id)
        .appending(component: "ink.png")
    } else {
      url = url.appending(path: "images").appending(component: item.screen.name)
    }
    let (file, response) = try await session.download(from: url)
    do {
      guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
        throw ExchangeError.unavailable
      }
      let input = try FileHandle(forReadingFrom: file)
      defer { try? input.close() }
      var hash = SHA256()
      while let block = try input.read(upToCount: 64 * 1024), !block.isEmpty {
        try Task.checkCancellation()
        hash.update(data: block)
      }
      guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == expected else {
        throw ExchangeError.conflict
      }
      return file
    } catch {
      try? FileManager.default.removeItem(at: file)
      throw error
    }
  }

  static func attachment(_ item: Picture, _ name: String? = nil) async throws -> Data? {
    var url = item.remoteURL
    let expected: String
    if let name {
      guard let m = item.message, let digest = m.files[name] else { return nil }
      url = url.appending(path: "messages").appending(component: m.id).appending(component: name)
      expected = digest
    } else {
      url = url.appending(path: "images").appending(component: item.screen.name)
      expected = item.screen.hash
    }
    let data = try await request(url)
    guard digest(data) == expected else { throw ExchangeError.conflict }
    return data
  }
  static func open(_ item: Picture) async throws -> Attachment {
    guard let original = try await attachment(item) else { throw ExchangeError.invalid }
    return try await Attachment(
      original: original, annotation: attachment(item, "ink.png"),
      text: String(decoding: attachment(item, "note.txt") ?? Data(), as: UTF8.self),
      audio: attachment(item, "voice.m4a"))
  }
  static func send(_ item: Picture, id: UUID, files: [String: Data]) async throws {
    let message = Message(
      schema: 1, id: id.uuidString.lowercased(), token: item.turn.post.token,
      screen: item.screen.id,
      created: Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
      files: files.mapValues(digest),
      map: item.turn.post.mapOverview ? MapReceipt.parse(files) : nil)
    let data = try await request(
      item.remoteURL.appending(path: "messages"),
      upload: Upload(message: message, attachments: files))
    let saved = try JSONDecoder().decode(Message.self, from: data)
    guard saved.schema == 1, saved.id == message.id, saved.token == message.token,
      saved.screen == message.screen, saved.files == message.files
    else { throw ExchangeError.conflict }
  }
}
extension Picture {
  var remoteURL: URL {
    turn.root.appending(path: "v1/posts").appending(component: turn.post.session).appending(
      component: turn.post.round)
  }
}
struct SyncError: LocalizedError {
  let code: Int
  var errorDescription: String? { "同期できませんでした（HTTP " + String(code) + "）。接続先と添付を確認してください。" }
}
