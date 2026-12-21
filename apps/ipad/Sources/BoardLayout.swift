import PencilKit
import UIKit

// Map coordinates are independent of window size, zoom, and scroll position.
struct BoardLayout {
  struct Slot {
    let image: CGRect
    let version: Int
    let title: String
    let group: String?
    var bounds: CGRect { image.insetBy(dx: -18, dy: -40) }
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
    for item in cards {
      let screen = item.screen
      let old = versions[screen.id]
      let version = screen.version ?? ((old?.1 ?? 0) + (old?.0 == screen.hash ? 0 : 1))
      versions[screen.id] = (screen.hash, version)
      let set = item.turn.post.groups?.first { $0.members.contains(screen.id) }
      let key = set.map { item.turn.id + "/" + $0.id }
      let grid = set?.layout == "grid"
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
      let rect = aspectFit(ratio, cell)
      let round = Int(item.turn.post.round.dropFirst()) ?? 0
      let label =
        (set == nil ? "" : screen.caption + "  ·  ") + "v" + String(version) + "  ·  #"
        + String(round)
      let slot = Slot(image: rect, version: version, title: label, group: key)
      result.append(slot)
      occupied = occupied.union(slot.bounds)
    }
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

  // A shared gutter belongs to the closest image. Retain both ends of
  // connecting strokes, including lines drawn outside the visible viewport.
  func regions(_ drawing: PKDrawing) -> [Int: CGRect] {
    var result: [Int: CGRect] = [:]
    for stroke in drawing.strokes {
      let rect = stroke.renderBounds
      var hits = [Int]()
      var nearest: Int?
      var distance = CGFloat.infinity
      for (i, s) in slots.enumerated() {
        if s.bounds.intersects(rect) { hits.append(i) }
        let dx = max(0, s.image.minX - rect.maxX, rect.minX - s.image.maxX)
        let dy = max(0, s.image.minY - rect.maxY, rect.minY - s.image.maxY)
        if dx * dx + dy * dy < distance {
          distance = dx * dx + dy * dy
          nearest = i
        }
      }
      if hits.isEmpty, let nearest { hits = [nearest] }
      for i in hits {
        let image = slots[i].image
        let part = hits.count == 1 ? rect : rect.intersection(image.insetBy(dx: -18, dy: -40))
        result[i] = (result[i] ?? image).union(part)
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
    let size = CGSize(width: source.width, height: source.height)
    let page = aspectFit(crop.width / crop.height, CGRect(origin: .zero, size: size))
    let z = page.width / crop.width
    guard
      let ctx = CGContext(
        data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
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
