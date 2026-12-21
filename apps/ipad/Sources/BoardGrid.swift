import UIKit

// Grid lines live behind the paper, outside PencilKit and both PNG renderers.
@MainActor
final class BoardGrid {
  let layer = CAShapeLayer()

  init() {
    layer.fillColor = nil
  }

  func updateAppearance(_ traits: UITraitCollection) {
    let dark = traits.userInterfaceStyle == .dark
    let contrast = traits.accessibilityContrast == .high
    layer.strokeColor =
      (dark
      ? UIColor(white: 1, alpha: contrast ? 0.24 : 0.13)
      : UIColor(red: 0.25, green: 0.32, blue: 0.46, alpha: contrast ? 0.3 : 0.17)).cgColor
  }

  // Subdivide by powers of two so existing guides stay anchored to the map.
  static func spacing(at zoom: CGFloat) -> CGFloat {
    let nominal = 32 * zoom
    return nominal * pow(2, ceil(log2(24 / nominal)))
  }

  func align(size: CGSize, zoom: CGFloat, offset: CGPoint, displayScale: CGFloat) {
    guard !layer.isHidden, zoom > 0, displayScale > 0 else { return }
    let step = Self.spacing(at: zoom)
    let path = CGMutablePath()
    func lines(length: CGFloat, offset: CGFloat, draw: (CGFloat) -> Void) {
      var position = (-offset).truncatingRemainder(dividingBy: step)
      while position <= length {
        draw((floor(position * displayScale) + 0.5) / displayScale)
        position += step
      }
    }
    lines(length: size.width, offset: offset.x) { x in
      path.move(to: CGPoint(x: x, y: 0))
      path.addLine(to: CGPoint(x: x, y: size.height))
    }
    lines(length: size.height, offset: offset.y) { y in
      path.move(to: CGPoint(x: 0, y: y))
      path.addLine(to: CGPoint(x: size.width, y: y))
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.frame = CGRect(origin: .zero, size: size)
    layer.lineWidth = 1 / displayScale
    layer.path = path
    CATransaction.commit()
  }
}
