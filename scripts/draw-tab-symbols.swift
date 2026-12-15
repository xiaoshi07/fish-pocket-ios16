// Draws the tab bar's own SF Symbols into app/Shared/Symbols.xcassets, a catalog of its own so the
// widget extension has them too (the Bot and Mini App controls show `fp.bot` and `fp.miniapp`):
// - 会话's speech bubble, `fp.message` and `fp.message.fill`. The system's own `message` may only
//   stand for Apple's Messages app, so this is our own drawing in the same spirit.
// - Bot's character, `fp.bot` and `fp.bot.fill`: the outline of the default Bot (`gumdrop` in
//   BotCharacter.swift) with its two eyes, so the tab looks like the Bots it opens. SF Symbols has no
//   robot, and the smiley it had said nothing about Bots.
// - 待办's box with a check, `fp.todo` and `fp.todo.fill`: as round and as big as the other two, so
//   the bar reads as one set. The system's clipboard was taller than its neighbours and busy inside.
// - The pinned Mini App's tab, `fp.miniapp` and `fp.miniapp.fill`: one mark for every app, whatever
//   its own icon (an emoji or a picture would turn into a blot as a tab bar's template). The Mini Apps
//   row of 探索 draws a circle behind a soft square; this is that, at the others' size.
// - 活动 while music Fish Pocket put on is playing, `fp.todo.playing` and `fp.todo.playing.fill`: the
//   same box with three level bars in place of the check, so the tab says so without a bar of its
//   own above the tab bar.
//
//   swift scripts/draw-tab-symbols.swift app/Shared/Symbols.xcassets
//
// It writes a full SF Symbols template (template v.3.0): all nine weights at the three scales, so the
// symbol follows the text's weight, Dynamic Type and image scale like a system one does.
//
import Foundation
import CoreGraphics

// One design, stroked at each weight: a skeleton (the line down the middle of the stroke) is drawn
// once, then stroked at the weight's thickness. The filled form is the skeleton's area plus the
// outer half of the same stroke, so outline and fill line up at every weight.

let weights = ["Ultralight","Thin","Light","Regular","Medium","Semibold","Bold","Heavy","Black"]
let colX: [Double] = [559.711, 856.422, 1153.13, 1449.84, 1746.56, 2043.27, 2339.98, 2636.69, 2933.4]
let baselines: [String: Double] = ["S": 696, "M": 1126, "L": 1556]
// Stroke thickness per weight at each scale, measured from the system's own symbols at 100 pt.
let strokes: [String: [Double]] = [
  "S": [2.25, 3.25, 5.5, 7.0, 8.25, 9.25, 10.5, 12.25, 13.75],
  "M": [2.3, 3.5, 6.0, 8.0, 9.25, 10.75, 12.25, 14.75, 16.75],
  "L": [2.5, 4.0, 6.5, 8.75, 10.75, 12.0, 14.0, 17.0, 19.5],
]
// The skeleton grows a little with weight, as the system's symbols do.
let growth: [Double] = [0.988, 0.993, 0.998, 1.0, 1.012, 1.014, 1.024, 1.036, 1.046]
let scaleOf: [String: Double] = ["S": 0.80, "M": 1.0, "L": 1.28]

// Skeletons at Regular, medium scale. y up, baseline 0, cap height 70.459.
let A0 = 53.0, B0 = 41.5
func bubble() -> CGMutablePath {
  let p = CGMutablePath()
  let cy = 0.0
  func pt(_ deg: Double) -> CGPoint { let r = deg * .pi / 180; return CGPoint(x: A0 * cos(r), y: cy + B0 * sin(r)) }
  func tan(_ deg: Double) -> CGPoint { let r = deg * .pi / 180; let v = CGPoint(x: -A0 * sin(r), y: B0 * cos(r)); let l = hypot(v.x, v.y); return CGPoint(x: v.x / l, y: v.y / l) }
  let t1 = 212.0, t2 = 250.0
  let p1 = pt(t1), p2 = pt(t2)
  let tip = CGPoint(x: -A0 * 0.88, y: -B0 - 5.5)
  p.move(to: p2)
  // the body: from where the tail rejoins at the bottom, round the right, the top and the left.
  p.addArc(center: .zero, radius: 1, startAngle: t2 * .pi / 180, endAngle: (t1 + 360) * .pi / 180, clockwise: false,
           transform: CGAffineTransform(translationX: 0, y: cy).scaledBy(x: A0, y: B0))
  // down the left side, drawing in a little, then out into the tip
  let d1 = tan(t1)
  p.addCurve(to: tip,
             control1: CGPoint(x: p1.x + d1.x * 9, y: p1.y + d1.y * 9),
             control2: CGPoint(x: tip.x + 4.0, y: tip.y + 5.0))
  // from the tip back along the bottom into the body, meeting it smoothly
  let d2 = tan(t2)
  p.addCurve(to: p2,
             control1: CGPoint(x: tip.x + 6.0, y: tip.y - 0.5),
             control2: CGPoint(x: p2.x - d2.x * 8, y: p2.y - d2.y * 8))
  p.closeSubpath()
  return p
}

// The gumdrop: a round top on a flat-bottomed body with rounded corners, 76 across in BotCharacter's
// 100-grid, drawn here a little larger to sit as big as the system's round symbols.
let botScale = 1.13
func bot() -> CGMutablePath {
  let k = botScale, r = 38.0 * k, c = 13.0 * k
  let p = CGMutablePath()
  p.move(to: CGPoint(x: -r, y: 0))
  p.addArc(center: .zero, radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
  p.addLine(to: CGPoint(x: r, y: -r + c))
  p.addArc(tangent1End: CGPoint(x: r, y: -r), tangent2End: CGPoint(x: r - c, y: -r), radius: c)
  p.addLine(to: CGPoint(x: -r + c, y: -r))
  p.addArc(tangent1End: CGPoint(x: -r, y: -r), tangent2End: CGPoint(x: -r, y: -r + c), radius: c)
  p.closeSubpath()
  return p
}
// Its eyes, two upright capsules a little below the middle. They thicken with the weight like the
// line does, so a thin outline does not get heavy eyes.
func botEyes(stroke: Double) -> CGPath {
  let k = botScale, w = 4.2 + stroke * 0.6, h = w * 1.75, gap = 21.0 * k, y = -2.0 * k
  let p = CGMutablePath()
  for x in [-gap / 2, gap / 2] {
    p.addRoundedRect(in: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), cornerWidth: w / 2, cornerHeight: w / 2)
  }
  return p
}

// A soft square, as wide as the gumdrop looks (a square carries more ink than a round top, so it is
// drawn a little narrower than the Bot's 86), with corners nearly as round.
func todoBox() -> CGMutablePath {
  let side = 84.0, corner = 34.0
  let p = CGMutablePath()
  p.addRoundedRect(in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), cornerWidth: corner, cornerHeight: corner)
  return p
}
// The check in it, an open line stroked like the outline.
func todoCheck() -> CGPath {
  let p = CGMutablePath()
  p.move(to: CGPoint(x: -17.25, y: 0.15))
  p.addLine(to: CGPoint(x: -5.2, y: -11.9))
  p.addLine(to: CGPoint(x: 18.4, y: 12.8))
  return p
}

// Three level bars standing on one line, in place of the check: music playing.
func todoBars() -> CGPath {
  let p = CGMutablePath()
  for (x, top) in [(-15.0, 3.0), (0.0, 15.0), (15.0, 8.0)] {
    p.move(to: CGPoint(x: x, y: -14.0))
    p.addLine(to: CGPoint(x: x, y: top))
  }
  return p
}

// The Mini App: a soft square at the lower right, and the part of a circle at the upper left that
// shows behind it. Together as wide as the 待办 box.
let appSide = 52.0, appRadius = 26.0
let appSquareCenter = CGPoint(x: 15.0, y: -15.0), appCircleCenter = CGPoint(x: -15.0, y: 15.0)
func appSquare() -> CGMutablePath {
  let p = CGMutablePath()
  p.addRoundedRect(in: CGRect(x: appSquareCenter.x - appSide / 2, y: appSquareCenter.y - appSide / 2, width: appSide, height: appSide),
                   cornerWidth: 17, cornerHeight: 17)
  return p
}
// From where the circle meets the square's top edge, round the far side to where it meets its left
// edge: the arc stops at the square's outline, so the two meet without crossing.
func appCircle() -> CGPath {
  let top = appSquareCenter.y + appSide / 2, left = appSquareCenter.x - appSide / 2
  let dy = top - appCircleCenter.y, dx = left - appCircleCenter.x
  let start = atan2(dy, (appRadius * appRadius - dy * dy).squareRoot())
  let end = atan2(-(appRadius * appRadius - dx * dx).squareRoot(), dx) + 2 * .pi
  let p = CGMutablePath()
  p.addArc(center: appCircleCenter, radius: appRadius, startAngle: start, endAngle: end, clockwise: false)
  return p
}

struct Design {
  let name: String
  let skeleton: () -> CGMutablePath
  var eyes: ((Double) -> CGPath)? = nil
  /// Open lines inside, stroked at the outline's weight.
  var marks: (() -> CGPath)? = nil
  /// The marks lie outside the skeleton: stroked in the filled form too, not cut out of it.
  var marksOutside = false
  let lift: Double
}
let designs = [
  // The bubble's tail hangs below, so its ink sits a little above the cap height's middle.
  Design(name: "fp.message", skeleton: bubble, lift: 2.0),
  Design(name: "fp.bot", skeleton: bot, eyes: botEyes, lift: 0),
  Design(name: "fp.todo", skeleton: todoBox, marks: todoCheck, lift: 0),
  Design(name: "fp.todo.playing", skeleton: todoBox, marks: todoBars, lift: 0),
  Design(name: "fp.miniapp", skeleton: appSquare, marks: appCircle, marksOutside: true, lift: 0),
]

func svgPath(_ path: CGPath, dx: Double, dy: Double) -> String {
  var d = ""
  func q(_ p: CGPoint) -> String { "\(String(format: "%.3f", Double(p.x) - dx)) \(String(format: "%.3f", -(Double(p.y)) + dy))" }
  path.applyWithBlock { e in
    let pts = e.pointee.points
    switch e.pointee.type {
    case .moveToPoint: d += "M\(q(pts[0]))"
    case .addLineToPoint: d += "L\(q(pts[0]))"
    case .addQuadCurveToPoint: d += "Q\(q(pts[0])) \(q(pts[1]))"
    case .addCurveToPoint: d += "C\(q(pts[0])) \(q(pts[1])) \(q(pts[2]))"
    case .closeSubpath: d += "Z"
    @unknown default: break
    }
  }
  return d
}

// Eyes and marks, where a design has them, are solid in the outline and cut out of the filled form.
func glyph(_ design: Design, fill: Bool, weight w: Int, scale s: String) -> CGPath {
  let k = scaleOf[s]! * growth[w]
  var t = CGAffineTransform(scaleX: k, y: k)
  let sk = design.skeleton().copy(using: &t)!
  let width = strokes[s]![w]
  let stroked = sk.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
  var shape = fill ? sk.union(stroked, using: .winding) : stroked.normalized(using: .winding)
  if let marks = design.marks?().copy(using: &t)?.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4) {
    shape = fill && !design.marksOutside ? shape.subtracting(marks, using: .winding) : shape.union(marks, using: .winding)
  }
  guard let eyes = design.eyes?(width / scaleOf[s]!).copy(using: &t) else { return shape }
  return fill ? shape.subtracting(eyes, using: .winding) : shape.union(eyes, using: .winding)
}

func template(_ design: Design, fill: Bool, name: String) -> String {
  var guides = "", symbols = ""
  for (s, base) in baselines.sorted(by: { $0.value < $1.value }) {
    guides += """
      <line id="Baseline-\(s)" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="\(base)" y2="\(base)"/>
      <line id="Capline-\(s)" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="\(String(format: "%.3f", base - 70.459))" y2="\(String(format: "%.3f", base - 70.459))"/>

    """
    for (i, wName) in weights.enumerated() {
      let g = glyph(design, fill: fill, weight: i, scale: s)
      let b = g.boundingBoxOfPath
      // Centred on the column, and on the cap height's middle (lifted where a tail hangs below).
      let left = colX[i] - Double(b.width) / 2
      let midY = 70.459 / 2 + design.lift * scaleOf[s]!
      let dy = midY - Double(b.midY) // shift up so the ink's middle sits there
      // path coordinates: x from 0 at the left margin, y negative upward from the baseline
      let d = svgPath(g, dx: Double(b.minX), dy: -dy)
      guides += """
        <line id="left-margin-\(wName)-\(s)" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="\(String(format: "%.3f", left))" x2="\(String(format: "%.3f", left))" y1="\(base - 95)" y2="\(base + 24)"/>
        <line id="right-margin-\(wName)-\(s)" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="\(String(format: "%.3f", left + Double(b.width)))" x2="\(String(format: "%.3f", left + Double(b.width)))" y1="\(base - 95)" y2="\(base + 24)"/>

      """
      symbols += """
        <g id="\(wName)-\(s)" transform="matrix(1 0 0 1 \(String(format: "%.3f", left)) \(base))">
         <path class="monochrome-0 multicolor-0:tintColor hierarchical-0:primary SFSymbolsPreviewWireframe" d="\(d)"/>
        </g>

      """
    }
  }
  return """
  <?xml version="1.0" encoding="UTF-8"?>
  <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
  <svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">
   <!--glyph: "\(name)", point size: 100.0, template writer version: "fish-pocket"-->
   <style>.SFSymbolsPreviewWireframe {fill:none;opacity:1.0;stroke:black;stroke-width:0.5}
  </style>
   <g id="Notes">
    <rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>
    <text id="template-version" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;" transform="matrix(1 0 0 1 3036 1933)">Template v.3.0</text>
    <text id="descriptive-name" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;" transform="matrix(1 0 0 1 3036 1969)">\(name)</text>
   </g>
   <g id="Guides">
  \(guides) </g>
   <g id="Symbols">
  \(symbols) </g>
  </svg>

  """
}

guard CommandLine.arguments.count == 2 else {
  print("usage: swift scripts/draw-tab-symbols.swift <asset catalog folder>"); exit(1)
}
let out = CommandLine.arguments[1]
for design in designs { for fill in [false, true] {
  let name = fill ? "\(design.name).fill" : design.name
  let dir = "\(out)/\(name).symbolset"
  try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
  try! template(design, fill: fill, name: name).write(toFile: "\(dir)/\(name).svg", atomically: true, encoding: .utf8)
  try! """
  {
    "info" : { "author" : "xcode", "version" : 1 },
    "symbols" : [ { "filename" : "\(name).svg", "idiom" : "universal" } ]
  }

  """.write(toFile: "\(dir)/Contents.json", atomically: true, encoding: .utf8)
}}
