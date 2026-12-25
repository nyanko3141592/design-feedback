import PencilKit
import UIKit

// Map coordinates are independent of window size, zoom, and scroll position.
struct BoardLayout {
  struct Slot {
    let cell: CGRect
    let image: CGRect
    let version: Int
    let title: String
    let group: String?
    var bounds: CGRect { cell.insetBy(dx: -17, dy: -32) }
  }
  let headers: [String: CGRect]

  // Version identity follows the bytes, independently of post and reply counts.
  static func history(_ items: [TimelineItem]) -> [Picture] {
    var last = [String: Post.Screen]()
    var result = [Picture]()
    for picture in pictures(items).sorted(by: {
      (Int($0.turn.post.round.dropFirst()) ?? 0) < (Int($1.turn.post.round.dropFirst()) ?? 0)
    }) {
      var screen = picture.screen
      let old = last[screen.id]
      let same = old?.hash == screen.hash
      screen.changed = old != nil && !same
      screen.revision = screen.revision ?? ((old?.revision ?? 0) + (same ? 0 : 1))
      screen.versionID =
        screen.versionID ?? (same ? old?.versionID : picture.turn.post.round + "/" + screen.id)
      screen.parentVersionID =
        screen.parentVersionID ?? (same ? old?.parentVersionID : old?.versionID)
      last[screen.id] = screen
      result.append(Picture(turn: picture.turn, screen: screen))
    }
    return result
  }
  static func latest(_ history: [Picture]) -> [Picture] {
    var cards = [Picture]()
    var previous: String?
    for card in history {
      if card.turn.id != previous {
        previous = card.turn.id
        let removed = Set(card.turn.post.removed)
        let current = Set(card.turn.post.images.map(\.id))
        cards.removeAll { removed.contains($0.screen.name) && !current.contains($0.screen.id) }
      }
      if let index = cards.firstIndex(where: { $0.screen.id == card.screen.id }) {
        cards[index] = card
      } else {
        cards.append(card)
      }
    }
    // Group membership can change without changing the image bytes.
    var seen = Set<String>()
    return cards.flatMap { card -> [Picture] in
      let members =
        card.turn.post.groups?.first { $0.members.contains(card.screen.id) }?.members ?? [
          card.screen.id
        ]
      return members.compactMap { id in
        guard let match = cards.first(where: { $0.screen.id == id && $0.turn.id == card.turn.id }),
          seen.insert(id).inserted
        else { return nil }
        return match
      }
    }
  }

  let links: [MapLink]
  let slots: [Slot]
  let extent: CGSize
  let content: CGRect
  static let margin: CGFloat = 2048
  static func pictures(_ items: [TimelineItem]) -> [Picture] {
    items.filter { $0.message == nil }.flatMap { event -> [Picture] in
      let post = event.turn.post
      let byID = Dictionary(uniqueKeysWithValues: post.images.map { ($0.id, $0) })
      var used = Set<String>()
      return post.images.flatMap { image -> [Picture] in
        let members = post.groups?.first { $0.members.contains(image.id) }?.members ?? [image.id]
        return members.compactMap { id in
          guard let member = byID[id], used.insert(id).inserted else { return nil }
          return Picture(turn: event.turn, screen: member)
        }
      }
    }
  }
  init(_ cards: [Picture] = []) {
    var result: [Slot] = []
    var versions: [String: (String, Int)] = [:]
    var x = Self.margin
    let top = Self.margin
    var gridStart = x
    var lastGrid: String?
    var position = 0
    var occupied = CGRect.null
    var headings = [String: CGRect]()
    for item in cards {
      let screen = item.screen
      let old = versions[screen.id]
      let version =
        screen.revision ?? screen.version ?? ((old?.1 ?? 0) + (old?.0 == screen.hash ? 0 : 1))
      versions[screen.id] = (screen.hash, version)
      let set = item.turn.post.groups?.first { $0.members.contains(screen.id) }
      let key = set.map { item.turn.id + "/" + $0.id }
      let grid = set != nil
      if key != lastGrid || !grid {
        gridStart = x
        position = 0
      }
      lastGrid = key
      let cell: CGRect
      let ratio = CGFloat(screen.width) / CGFloat(max(1, screen.height))
      if grid {
        let columns = (set?.members.count ?? 0) > 4 ? 3 : 2
        cell = CGRect(
          x: gridStart + CGFloat(position % columns) * 184,
          y: top + CGFloat(position / columns) * 218,
          width: 150, height: 150)
        position += 1
      } else {
        let w = min(520, ratio * 540)
        cell = CGRect(x: x, y: top, width: w, height: w / ratio)
      }
      x = max(x, cell.maxX + 36)
      if let key {
        let bar = CGRect(x: cell.minX, y: top - 94, width: cell.width, height: 50)
        headings[key] = (headings[key] ?? .null).union(bar)
        occupied = occupied.union(bar)
      }
      let rect = aspectFit(ratio, cell)
      let round =
        Int(
          (screen.versionID?.split(separator: "/").first.map(String.init) ?? item.turn.post.round)
            .dropFirst()) ?? 0
      let label =
        (screen.changed ? "● " : "") + "v" + String(version) + "  ·  #"
        + String(round) + (set == nil ? "" : " · " + screen.caption)
      let slot = Slot(cell: cell, image: rect, version: version, title: label, group: key)
      result.append(slot)
      occupied = occupied.union(slot.bounds)
    }
    headers = headings
    slots = result
    links = MapLink.resolve(cards, slots: result)
    for link in links { occupied = occupied.union(link.bounds) }
    content = occupied.isNull ? CGRect(x: top, y: top, width: 1, height: 1) : occupied
    extent = CGSize(width: content.maxX + top, height: content.maxY + top)
  }

  func overview(_ drawing: PKDrawing) -> CGRect {
    let ink = drawing.strokes.isEmpty ? CGRect.null : drawing.bounds
    return content.union(ink).insetBy(dx: -30, dy: -38)
  }

  // Clip each path segment to the rectangle on both axes. A curved arrow's
  // bounding box alone would also address cards that the line never touches.
  private func crosses(_ stroke: PKStroke, _ zone: CGRect) -> Bool {
    guard zone.intersects(stroke.renderBounds) else { return false }
    var previous: CGPoint?
    for point in stroke.path {
      let end = point.location.applying(stroke.transform)
      defer { previous = end }
      if zone.contains(end) { return true }
      guard let start = previous else { continue }
      var lower: CGFloat = 0
      var upper: CGFloat = 1
      func clips(_ a: CGFloat, _ b: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> Bool {
        if a == b { return lo <= a && a <= hi }
        let x = (lo - a) / (b - a)
        let y = (hi - a) / (b - a)
        lower = max(lower, min(x, y))
        upper = min(upper, max(x, y))
        return lower <= upper
      }
      if clips(start.x, end.x, zone.minX, zone.maxX) && clips(start.y, end.y, zone.minY, zone.maxY)
      {
        return true
      }
    }
    return false
  }

  func addressedGroups(_ drawing: PKDrawing) -> [String] {
    headers.compactMap { key, rect in
      drawing.strokes.contains { crosses($0, rect) } ? key : nil
    }.sorted()
  }

  // A stroke in open space has no image recipient.
  func regions(_ drawing: PKDrawing) -> [Int: CGRect] {
    var result = [Int: CGRect]()
    for stroke in drawing.strokes {
      let hits = slots.indices.compactMap { i -> (Int, CGRect)? in
        let slot = slots[i]
        let zone = slot.group == nil ? slot.cell.insetBy(dx: -17, dy: -124) : slot.bounds
        return crosses(stroke, zone) ? (i, zone) : nil
      }
      for (i, zone) in hits {
        // The hit area selects a recipient. Never use it to cut off a
        // single-card note that continues into the surrounding whitespace.
        let piece = hits.count == 1 ? stroke.renderBounds : stroke.renderBounds.intersection(zone)
        result[i] = (result[i] ?? slots[i].image).union(piece)
      }
    }
    return result.mapValues { $0.insetBy(dx: -16, dy: -16) }
  }

  @MainActor
  func render(_ picture: Picture, original: Data, drawing: PKDrawing, index: Int, crop: CGRect)
    throws -> Data
  {
    guard let image = UIImage(data: original) else { throw ExchangeError.invalid }
    let size = CGSize(width: picture.screen.width, height: picture.screen.height)
    return composite(size: size, crop: crop, drawing: drawing) {
      image.draw(in: slots[index].image)
    }
  }

  // Bound memory by rasterizing each thumbnail into the same destination.
  // No full-resolution array is retained when fitting a long conversation.
  @MainActor
  func snapshot(
    cards: [Picture], indices: [Int], anchor: Int, drawing: PKDrawing, exchange: Exchange
  ) async throws -> Data {
    let source = cards[anchor].screen
    let crop = indices.reduce(drawing.bounds) { $0.union(slots[$1].bounds) }.insetBy(
      dx: -16, dy: -16)
    let post = cards[anchor].turn
    let factor = min(3, 3072 / max(crop.width, crop.height))
    let size =
      (post.root.isFileURL || post.post.mapOverview)
      ? CGSize(width: max(1, ceil(crop.width * factor)), height: max(1, ceil(crop.height * factor)))
      : CGSize(width: source.width, height: source.height)
    let page = aspectFit(crop.width / crop.height, CGRect(origin: .zero, size: size))
    let z = page.width / crop.width
    guard
      let ctx = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw ExchangeError.invalid }
    ctx.setFillColor(UIColor.white.cgColor)
    ctx.fill(CGRect(origin: .zero, size: size))
    ctx.translateBy(x: page.minX, y: page.minY)
    ctx.scaleBy(x: z, y: z)
    ctx.clip(to: CGRect(origin: .zero, size: crop.size))
    for (i, slot) in slots.enumerated() where slot.image.intersects(crop) {
      let preview = try await exchange.thumbnail(cards[i])
      let r = slot.image
      ctx.draw(
        preview,
        in: CGRect(x: r.minX - crop.minX, y: crop.maxY - r.maxY, width: r.width, height: r.height))
    }
    guard let overlay = drawing.image(from: crop, scale: z).cgImage else {
      throw ExchangeError.invalid
    }
    ctx.draw(overlay, in: CGRect(origin: .zero, size: crop.size))
    guard let png = ctx.makeImage().flatMap({ UIImage(cgImage: $0).pngData() }) else {
      throw ExchangeError.invalid
    }
    return png
  }

  @MainActor
  func composite(size: CGSize, crop: CGRect, drawing: PKDrawing, background: () -> Void) -> Data {
    let page = aspectFit(crop.width / crop.height, CGRect(origin: .zero, size: size))
    let scale = page.width / crop.width
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(size: size, format: format).pngData { ctx in
      UIColor.white.setFill()
      ctx.fill(CGRect(origin: .zero, size: size))
      ctx.cgContext.translateBy(x: page.minX, y: page.minY)
      ctx.cgContext.scaleBy(x: scale, y: scale)
      ctx.cgContext.translateBy(x: -crop.minX, y: -crop.minY)
      ctx.cgContext.clip(to: crop)
      background()
      drawing.image(from: crop, scale: scale).draw(in: crop)
    }
  }
}

private func aspectFit(_ ratio: CGFloat, _ box: CGRect) -> CGRect {
  let w = min(box.width, ratio * box.height)
  return CGRect(x: box.midX - w / 2, y: box.midY - w / ratio / 2, width: w, height: w / ratio)
}
