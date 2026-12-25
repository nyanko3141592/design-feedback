import PencilKit

// One small journal per conversation. Keep pending PNGs on disk, so retry
// after a lost acknowledgement sends byte-identical attachments with the same UUID.
struct BoardDelivery: Codable {
  struct Part: Codable {
    let id: UUID
    let card: Int
    let crop: CGRect?
    var saved = false
  }
  struct Envelope: Codable {
    let id: String
    let part, total: Int
    let kind: String
    let targets, groups: [String]
    let versions: [String]
  }
  let id: UUID
  let cards: [String]
  let tokens: [String]
  let drawing: Data
  let groups: [String]
  let related: [Int]
  var parts: [Part]

  static func directory(_ key: String) -> URL {
    URL.applicationSupportDirectory.appending(path: "map-outbox").appending(
      path: SyncClient.digest(Data(key.utf8)))
  }
  static func read(_ dir: URL) throws -> Self? {
    let file = dir.appending(path: "pending.json")
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
  }
  func store(_ dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try JSONEncoder().encode(self).write(to: dir.appending(path: "pending.json"), options: .atomic)
  }
  @MainActor init?(_ session: BoardSession) {
    let pictures = session.cards
    let ink = session.canvas.drawing
    guard !pictures.isEmpty, !ink.strokes.isEmpty else { return nil }
    id = UUID()
    cards = pictures.map(\.id)
    tokens = pictures.map { $0.turn.post.token }
    drawing = ink.dataRepresentation()
    let layout = session.layout
    let selected = session.groupTarget.map { [$0] } ?? layout.addressedGroups(ink)
    groups = selected
    let crops = session.groupTarget == nil ? layout.regions(ink) : [:]
    let indices = layout.slots.indices.filter { i in
      crops[i] != nil || selected.contains(layout.slots[i].group ?? "")
    }
    related = indices
    // A schema-1 receipt requires an original. This is only a transport anchor.
    let choices = indices.isEmpty ? Array(pictures.indices) : indices
    let anchor = choices.max { a, b in
      let x = pictures[a].screen
      let y = pictures[b].screen
      return x.width * x.height < y.width * y.height
    }!
    parts =
      crops.keys.sorted().map { Part(id: UUID(), card: $0, crop: crops[$0]) } + [
        Part(id: UUID(), card: anchor, crop: nil)
      ]
  }
  func note(_ index: Int, pictures: [Picture]) throws -> String {
    let part = parts[index]
    let recipients = part.crop == nil ? related : [part.card]
    let header = Envelope(
      id: id.uuidString.lowercased(), part: index, total: parts.count,
      kind: part.crop == nil ? "overview" : "crop",
      targets: recipients.map { pictures[$0].screen.id }, groups: part.crop == nil ? groups : [],
      versions: recipients.map { pictures[$0].screen.versionID ?? pictures[$0].id })
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let body = part.crop != nil ? "" : (groups.isEmpty ? "\nマップ全体図" : "\nマップ全体図 · セット全体")
    return "DFMAP1 " + String(decoding: try encoder.encode(header), as: UTF8.self) + body
  }
}
extension BoardSession {
  func restoreDelivery(_ history: [Picture]) {
    guard !busy, delivery == nil, let directory = outbox else { return }
    do {
      guard let job = try BoardDelivery.read(directory) else { return }
      let source = Dictionary(uniqueKeysWithValues: history.map { ($0.id, $0) })
      let pinned = job.cards.compactMap { source[$0] }
      guard pinned.map({ $0.turn.post.token }) == job.tokens else { throw ExchangeError.conflict }
      let ink = try PKDrawing(data: job.drawing)
      delivery = job
      cards = pinned
      layout = BoardLayout(pinned)
      canvas.drawing = ink
      canvas.isUserInteractionEnabled = false
      hasInk = true
      surface?.reload()
    } catch { failure = error.localizedDescription }
  }
  func send(_ exchange: Exchange) async {
    guard !busy, let dir = outbox, var job = delivery ?? BoardDelivery(self) else { return }
    if delivery == nil {
      do {
        guard try BoardDelivery.read(dir) == nil else { throw ExchangeError.conflict }
      } catch {
        failure = "未完了の送信があります。元の投稿を再取得してください。"
        return
      }
    }
    busy = true
    failure = nil
    canvas.isUserInteractionEnabled = false
    defer {
      busy = false
      canvas.isUserInteractionEnabled = delivery == nil
    }
    do {
      try job.store(dir)
      delivery = job
      let ink = try PKDrawing(data: job.drawing)
      for i in job.parts.indices where !job.parts[i].saved {
        let part = job.parts[i]
        let picture = cards[part.card]
        let source = try await exchange.open(picture)
        let file = dir.appending(path: part.id.uuidString + ".png")
        let png: Data
        if FileManager.default.fileExists(atPath: file.path) {
          png = try Data(contentsOf: file)
        } else {
          if let crop = part.crop {
            png = try autoreleasepool {
              try layout.render(
                picture, original: source.original, drawing: ink, index: part.card, crop: crop)
            }
          } else {
            png = try await layout.snapshot(
              cards: cards, indices: job.related, anchor: part.card, drawing: ink,
              exchange: exchange)
          }
          try png.write(to: file, options: .atomic)
        }
        try await exchange.save(
          picture, baseline: source, ink: png, text: job.note(i, pictures: cards), audio: nil,
          id: part.id)
        job.parts[i].saved = true
        delivery = job
        try job.store(dir)
        try? FileManager.default.removeItem(at: file)
      }
      try FileManager.default.removeItem(at: dir.appending(path: "pending.json"))
      delivery = nil
      canvas.drawing = PKDrawing()
      canvas.undoManager?.removeAllActions()
      targets = []
      hasInk = false
      groupTarget = nil
      feedback = "会話に送りました"
      arrange()
    } catch {
      failure =
        "未完了（\(job.parts.filter(\.saved).count)/\(job.parts.count)）。接続を確認し、不足分を再送してください。\n"
        + error.localizedDescription
    }
  }
}
