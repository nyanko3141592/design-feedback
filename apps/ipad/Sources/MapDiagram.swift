import UIKit

struct PostDiagram: Decodable {
  struct Edge: Decodable {
    let from, to: String
    let label: String?
  }
  let edges: [Edge]
  private enum CodingKeys: String, CodingKey { case edges }
  init(from decoder: Decoder) throws {
    // A malformed extension must never hide an otherwise readable post.
    let box = try? decoder.container(keyedBy: CodingKeys.self)
    let input = try? box?.decode([Edge].self, forKey: .edges)
    edges = Array((input ?? []).prefix(64))
  }
}

struct MapLink {
  let source, destination: CGRect
  let lane: CGFloat
  let label: String?
  var bounds: CGRect {
    source.union(destination).union(CGRect(x: source.midX, y: lane - 22, width: 1, height: 44))
  }

  static func resolve(_ cards: [Picture], slots: [BoardLayout.Slot]) -> [MapLink] {
    var result = [MapLink]()
    for indices in Dictionary(grouping: cards.indices, by: { cards[$0].turn.id }).values {
      guard let first = indices.first, let diagram = cards[first].turn.post.diagram else {
        continue
      }
      var frames = [String: CGRect]()
      for index in indices { frames[cards[index].screen.id] = slots[index].image }
      let top = frames.values.map(\.minY).min() ?? 0
      // Reuse a lane for disjoint connections, separate parallel and reverse edges.
      var lanes = [[ClosedRange<CGFloat>]]()
      for edge in diagram.edges {
        guard edge.from != edge.to, let a = frames[edge.from], let b = frames[edge.to] else {
          continue
        }
        let span = min(a.minX, b.minX)...max(a.maxX, b.maxX)
        let row = lanes.firstIndex { !$0.contains(where: { $0.overlaps(span) }) } ?? lanes.count
        if row == lanes.count { lanes.append([]) }
        lanes[row].append(span)
        result.append(
          MapLink(
            source: a, destination: b,
            lane: top - 104 - CGFloat(row) * min(60, 1800 / CGFloat(diagram.edges.count)),
            label: edge.label.map { String($0.prefix(40)) }))
      }
    }
    return result
  }
}

// A viewport-sized underlay. Neither the PencilKit drawing nor the exported PNGs contain guides.
final class DiagramView: UIView {
  private var links = [MapLink]()
  private var zoom: CGFloat = 1
  private var offset = CGPoint.zero
  func align(_ links: [MapLink], zoom: CGFloat, offset: CGPoint) {
    guard !links.isEmpty || !self.links.isEmpty else { return }
    self.links = links
    self.zoom = zoom
    self.offset = offset
    setNeedsDisplay()
  }
  override func draw(_ rect: CGRect) {
    let dark = traitCollection.userInterfaceStyle == .dark
    let color =
      dark
      ? UIColor(red: 0.68, green: 0.76, blue: 1, alpha: 1)
      : UIColor(red: 0.23, green: 0.31, blue: 0.66, alpha: 1)
    let fill = dark ? UIColor(white: 0.18, alpha: 1) : .white
    for link in links {
      func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x * zoom - offset.x, y: y * zoom - offset.y)
      }
      // Lower rows enter through the side gutter, clear of cards above them.
      func endpoint(_ r: CGRect, _ target: Bool) -> (CGPoint, CGPoint) {
        let lower = r.minY > BoardLayout.margin + 150
        let x = lower ? r.minX - 17 : r.midX + (target ? -1 : 1) * min(16, r.width / 6)
        let p = point(x, lower ? r.midY : r.minY)
        return (CGPoint(x: p.x, y: lower ? p.y : p.y - 29), point(x, link.lane))
      }
      let (a, b) = endpoint(link.source, false)
      let (d, c) = endpoint(link.destination, true)
      guard
        rect.intersects(
          CGRect(
            x: min(b.x, c.x) - 100, y: b.y - 22, width: abs(c.x - b.x) + 200,
            height: max(a.y, d.y) - b.y + 44))
      else { continue }
      let line = UIBezierPath()
      line.move(to: a)
      line.addLine(to: b)
      line.addLine(to: c)
      line.addLine(to: d)
      let side = link.destination.minY > BoardLayout.margin + 150
      let tip = side ? point(link.destination.minX, link.destination.midY) : d
      if side { line.addLine(to: tip) }
      let arrow = UIBezierPath()
      arrow.move(to: tip)
      arrow.addLine(to: CGPoint(x: tip.x - (side ? 8 : 4), y: tip.y - (side ? 4 : 8)))
      arrow.addLine(to: CGPoint(x: tip.x + (side ? -8 : 4), y: tip.y + (side ? 4 : -8)))
      arrow.close()
      color.setStroke()
      color.setFill()
      line.lineWidth = 1.8
      line.lineJoinStyle = .round
      line.stroke()
      arrow.fill()
      UIBezierPath(ovalIn: CGRect(x: a.x - 3, y: a.y - 3, width: 6, height: 6)).fill()
      if let label = link.label, !label.isEmpty {
        let font = UIFont.systemFont(ofSize: min(17, max(11, 16 * zoom)), weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (label as NSString).size(withAttributes: attrs)
        let box = CGRect(
          x: (b.x + c.x - size.width) / 2, y: b.y - size.height / 2, width: size.width,
          height: size.height)
        fill.setFill()
        UIBezierPath(roundedRect: box.insetBy(dx: -7, dy: -3), cornerRadius: 7).fill()
        (label as NSString).draw(at: box.origin, withAttributes: attrs)
      }
    }
  }
}
