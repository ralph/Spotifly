// make-covers.swift: draws the demo library's covers, artist pictures and avatar.
//
//   swiftc -O demo/make-covers.swift -o /tmp/make-covers && /tmp/make-covers demo
//
// Reads <demo>/library.json and writes <demo>/covers/<id>.jpg. Every artist, album and
// playlist is invented, and so is every cover: drawn here from shapes, gradients and type, so
// the screenshots show no one's real artwork. The drawing is seeded by the id, so a run gives
// the same pictures every time.

import AppKit
import CoreGraphics
import CoreText
import Foundation

let side = 800

struct Library: Decodable {
    struct Profile: Decodable { let id, name: String }
    struct Artist: Decodable { let id, name, style: String; let colors: [String] }
    struct Album: Decodable { let id, name, artist, style: String; let colors: [String]; let font: String }
    struct Playlist: Decodable { let id, name, style: String; let colors: [String] }
    let profile: Profile
    let artists: [Artist]
    let albums: [Album]
    let playlists: [Playlist]
}

// MARK: - Helpers

struct Seeded {
    var state: UInt64
    init(_ text: String) {
        state = 1_469_598_103_934_665_603
        for byte in text.utf8 { state = (state ^ UInt64(byte)) &* 1_099_511_628_211 }
    }

    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53)
    }

    mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * next() }
}

func color(_ hex: String, _ alpha: CGFloat = 1) -> CGColor {
    let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
    return CGColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                   blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
}

func linear(_ context: CGContext, _ colors: [CGColor], from start: CGPoint, to end: CGPoint) {
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func radial(_ context: CGContext, _ colors: [CGColor], at center: CGPoint, radius: CGFloat) {
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
    context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

/// Draws a line of text with its left edge, centre or right edge at `point`, its baseline there.
func text(_ context: CGContext, _ string: String, font name: String, size: CGFloat, color: CGColor,
          at point: CGPoint, align: CGFloat = 0, tracking: CGFloat = 0, width maxWidth: CGFloat? = nil)
{
    var fontSize = size
    func line(_ size: CGFloat) -> CTLine {
        let font = CTFontCreateWithName(name as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): tracking,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    }
    var ctLine = line(fontSize)
    if let maxWidth {
        while CTLineGetTypographicBounds(ctLine, nil, nil, nil) > maxWidth, fontSize > 10 {
            fontSize -= 2
            ctLine = line(fontSize)
        }
    }
    let width = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
    context.textPosition = CGPoint(x: point.x - CGFloat(width) * align, y: point.y)
    CTLineDraw(ctLine, context)
}

/// Fine grain, so flat colour reads as print rather than as a placeholder.
func grain(_ context: CGContext, _ random: inout Seeded, amount: CGFloat = 0.05) {
    for _ in 0 ..< 9000 {
        let light = random.next() > 0.5
        context.setFillColor(gray: light ? 1 : 0, alpha: amount * CGFloat(random.range(0.3, 1)))
        context.fill(CGRect(x: random.range(0, Double(side)), y: random.range(0, Double(side)), width: 1.6, height: 1.6))
    }
}

// MARK: - Styles

func sunset(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded) {
    let s = CGFloat(side)
    linear(c, [colors[2], colors[0], colors[1]], from: CGPoint(x: 0, y: s), to: CGPoint(x: 0, y: s * 0.35))
    // The sun, banded across its lower half.
    let sun = CGRect(x: s * 0.22, y: s * 0.30, width: s * 0.56, height: s * 0.56)
    c.saveGState()
    c.addEllipse(in: sun)
    c.clip()
    linear(c, [color("#fff3b0"), colors[1], colors[0]], from: CGPoint(x: 0, y: sun.maxY), to: CGPoint(x: 0, y: sun.minY))
    c.restoreGState()
    // Bands cut across its lower half, thicker towards the horizon.
    c.saveGState()
    c.addEllipse(in: sun)
    c.clip()
    for band in 0 ..< 6 {
        let y = sun.minY + s * 0.03 + CGFloat(band) * s * 0.045
        c.setFillColor(colors[2].copy(alpha: 0.9)!)
        c.fill(CGRect(x: sun.minX, y: y, width: sun.width, height: CGFloat(7 - band) * 3.4))
    }
    c.restoreGState()
    // A perspective grid for the street below the horizon.
    c.setFillColor(colors[2])
    c.fill(CGRect(x: 0, y: 0, width: s, height: s * 0.30))
    c.setStrokeColor(colors[0].copy(alpha: 0.85)!)
    c.setLineWidth(2)
    for i in 0 ... 14 {
        let x = s * CGFloat(i) / 14
        c.move(to: CGPoint(x: s / 2 + (x - s / 2) * 0.12, y: s * 0.30))
        c.addLine(to: CGPoint(x: s / 2 + (x - s / 2) * 2.4, y: 0))
    }
    for i in 0 ..< 7 {
        let y = s * 0.30 * pow(CGFloat(i) / 7, 1.8)
        c.move(to: CGPoint(x: 0, y: y))
        c.addLine(to: CGPoint(x: s, y: y))
    }
    c.strokePath()
    grain(c, &r)
}

func waves(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded) {
    let s = CGFloat(side)
    linear(c, [colors[0], colors[1]], from: CGPoint(x: 0, y: s), to: CGPoint(x: s, y: 0))
    for layer in 0 ..< 9 {
        let base = s * (0.08 + CGFloat(layer) * 0.09)
        let amplitude = CGFloat(r.range(10, 34))
        let phase = CGFloat(r.range(0, .pi * 2))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        for x in stride(from: 0, through: s, by: 8) {
            path.addLine(to: CGPoint(x: x, y: base + amplitude * sin(x / s * .pi * 3 + phase)))
        }
        path.addLine(to: CGPoint(x: s, y: 0))
        path.closeSubpath()
        c.addPath(path)
        c.setFillColor(colors[2].copy(alpha: 0.10 + 0.05 * CGFloat(9 - layer) / 9)!)
        c.fillPath()
    }
    radial(c, [color("#ffffff", 0.35), color("#ffffff", 0)], at: CGPoint(x: s * 0.72, y: s * 0.78), radius: s * 0.22)
    grain(c, &r, amount: 0.04)
}

func glow(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded) {
    let s = CGFloat(side)
    linear(c, [colors[2], colors[2].copy(alpha: 1)!, colors[1]], from: CGPoint(x: 0, y: s), to: CGPoint(x: 0, y: 0))
    // Floating lights, large to small.
    for i in 0 ..< 14 {
        let radius = s * CGFloat(r.range(0.03, 0.11)) * (i == 0 ? 2.6 : 1)
        let center = i == 0 ? CGPoint(x: s * 0.5, y: s * 0.56) : CGPoint(x: r.range(0.08, 0.92) * s, y: r.range(0.25, 0.92) * s)
        radial(c, [colors[0].copy(alpha: 0.95)!, colors[1].copy(alpha: 0.45)!, colors[1].copy(alpha: 0)!], at: center, radius: radius * 1.9)
        c.setFillColor(color("#fffaf0", 0.85))
        c.fillEllipse(in: CGRect(x: center.x - radius * 0.35, y: center.y - radius * 0.35, width: radius * 0.7, height: radius * 0.7))
    }
    grain(c, &r, amount: 0.05)
}

func typeCover(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded, title: String, artist: String, font: String) {
    let s = CGFloat(side)
    c.setFillColor(colors[0])
    c.fill(CGRect(x: 0, y: 0, width: s, height: s))
    c.setFillColor(colors[2])
    c.fillEllipse(in: CGRect(x: s * 0.52, y: s * 0.46, width: s * 0.62, height: s * 0.62))
    let words = title.uppercased().split(separator: " ").map(String.init)
    var y = s * 0.40
    for word in words.reversed() {
        text(c, word, font: font, size: s * 0.2, color: colors[1], at: CGPoint(x: s * 0.07, y: y), width: s * 0.86)
        y += s * 0.17
    }
    text(c, artist.uppercased(), font: "AvenirNext-DemiBold", size: s * 0.035, color: colors[1],
         at: CGPoint(x: s * 0.07, y: s * 0.07), tracking: 6)
    grain(c, &r, amount: 0.06)
}

func stripes(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded, title: String, font: String) {
    let s = CGFloat(side)
    c.setFillColor(colors[2])
    c.fill(CGRect(x: 0, y: 0, width: s, height: s))
    c.saveGState()
    c.translateBy(x: s / 2, y: s / 2)
    c.rotate(by: -.pi / 7)
    for i in -12 ... 12 {
        c.setFillColor(i % 3 == 0 ? colors[0] : (i % 3 == 1 ? colors[1] : colors[2]))
        c.fill(CGRect(x: CGFloat(i) * s * 0.07, y: -s, width: s * 0.07, height: s * 2))
    }
    c.restoreGState()
    c.setFillColor(colors[2])
    c.fill(CGRect(x: 0, y: s * 0.06, width: s, height: s * 0.2))
    text(c, title.uppercased(), font: font, size: s * 0.14, color: colors[1], at: CGPoint(x: s / 2, y: s * 0.11),
         align: 0.5, tracking: 2, width: s * 0.9)
    grain(c, &r, amount: 0.08)
}

func grid(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded) {
    let s = CGFloat(side)
    c.setFillColor(colors[4 % colors.count])
    c.fill(CGRect(x: 0, y: 0, width: s, height: s))
    let cell = s / 4
    for row in 0 ..< 4 {
        for column in 0 ..< 4 {
            let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
            c.setFillColor(colors[Int(r.range(0, 4)) % 4])
            c.fill(rect)
            c.setFillColor(colors[Int(r.range(0, 5)) % colors.count])
            switch Int(r.range(0, 4)) {
            case 0: c.fillEllipse(in: rect.insetBy(dx: cell * 0.12, dy: cell * 0.12))
            case 1:
                c.move(to: CGPoint(x: rect.minX, y: rect.minY))
                c.addArc(center: CGPoint(x: rect.minX, y: rect.minY), radius: cell, startAngle: 0, endAngle: .pi / 2, clockwise: false)
                c.closePath()
                c.fillPath()
            case 2: c.fill(rect.insetBy(dx: cell * 0.3, dy: 0))
            default:
                c.move(to: CGPoint(x: rect.minX, y: rect.minY))
                c.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                c.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                c.closePath()
                c.fillPath()
            }
        }
    }
    grain(c, &r, amount: 0.07)
}

func blobs(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded) {
    let s = CGFloat(side)
    c.setFillColor(colors[2])
    c.fill(CGRect(x: 0, y: 0, width: s, height: s))
    for i in 0 ..< 7 {
        let center = CGPoint(x: r.range(0.1, 0.9) * s, y: r.range(0.1, 0.9) * s)
        let tint = i % 3 == 0 ? colors[1] : colors[0]
        radial(c, [tint.copy(alpha: 0.9)!, tint.copy(alpha: 0)!], at: center, radius: s * CGFloat(r.range(0.25, 0.5)))
    }
    // A brass ring, like a spotlight on a stage.
    c.setStrokeColor(colors[1].copy(alpha: 0.9)!)
    c.setLineWidth(s * 0.012)
    c.strokeEllipse(in: CGRect(x: s * 0.2, y: s * 0.2, width: s * 0.6, height: s * 0.6))
    grain(c, &r, amount: 0.06)
}

func rings(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded) {
    let s = CGFloat(side)
    c.setFillColor(colors[1])
    c.fill(CGRect(x: 0, y: 0, width: s, height: s))
    let center = CGPoint(x: s * CGFloat(r.range(0.35, 0.65)), y: s * CGFloat(r.range(0.35, 0.65)))
    for i in (0 ..< 9).reversed() {
        let radius = s * 0.09 * CGFloat(i + 1)
        c.setFillColor(colors[i % colors.count])
        c.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
    grain(c, &r, amount: 0.05)
}

func orbit(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded) {
    let s = CGFloat(side)
    linear(c, [colors[2], color("#2a1b5e")], from: CGPoint(x: 0, y: 0), to: CGPoint(x: s, y: s))
    for _ in 0 ..< 220 {
        let size = CGFloat(r.range(0.8, 2.6))
        c.setFillColor(color("#ffffff", CGFloat(r.range(0.3, 0.95))))
        c.fillEllipse(in: CGRect(x: r.range(0, Double(s)), y: r.range(0, Double(s)), width: size, height: size))
    }
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    c.setStrokeColor(colors[3].copy(alpha: 0.35)!)
    c.setLineWidth(2)
    for i in 1 ... 4 {
        let radius = s * 0.11 * CGFloat(i)
        c.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius * 0.42, width: radius * 2, height: radius * 0.84))
    }
    radial(c, [colors[0], colors[0].copy(alpha: 0.9)!, colors[1].copy(alpha: 0)!], at: center, radius: s * 0.16)
    for i in 1 ... 4 {
        let angle = CGFloat(r.range(0, .pi * 2))
        let radius = s * 0.11 * CGFloat(i)
        let planet = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * 0.42 * sin(angle))
        c.setFillColor(i % 2 == 0 ? colors[1] : colors[3])
        c.fillEllipse(in: CGRect(x: planet.x - 9, y: planet.y - 9, width: 18, height: 18))
    }
    grain(c, &r, amount: 0.04)
}

func playlist(_ c: CGContext, _ colors: [CGColor], _ r: inout Seeded, title: String) {
    let s = CGFloat(side)
    linear(c, colors, from: CGPoint(x: 0, y: s), to: CGPoint(x: s, y: 0))
    radial(c, [color("#ffffff", 0.25), color("#ffffff", 0)], at: CGPoint(x: s * 0.8, y: s * 0.85), radius: s * 0.5)
    let words = title.split(separator: " ").map(String.init)
    var y = s * 0.12
    for word in words.reversed() {
        text(c, word, font: "AvenirNext-Heavy", size: s * 0.13, color: color("#ffffff"), at: CGPoint(x: s * 0.08, y: y), width: s * 0.84)
        y += s * 0.13
    }
    grain(c, &r, amount: 0.04)
}

func avatar(_ c: CGContext, name: String, _ r: inout Seeded) {
    let s = CGFloat(side)
    linear(c, [color("#7f5af0"), color("#ff6a88"), color("#ffb86c")], from: CGPoint(x: 0, y: 0), to: CGPoint(x: s, y: s))
    let initials = name.split(separator: " ").compactMap(\.first).map(String.init).joined()
    text(c, initials, font: "AvenirNext-Bold", size: s * 0.36, color: color("#ffffff"), at: CGPoint(x: s / 2, y: s * 0.37), align: 0.5)
    grain(c, &r, amount: 0.03)
}

// MARK: - Main

func render(_ name: String, into folder: URL, draw: (CGContext) -> Void) {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    draw(context)
    let image = NSBitmapImageRep(cgImage: context.makeImage()!)
    let data = image.representation(using: .jpeg, properties: [.compressionFactor: 0.88])!
    try! data.write(to: folder.appending(path: "\(name).jpg"))
}

let demo = URL(filePath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "demo")
let library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: demo.appending(path: "library.json")))
let covers = demo.appending(path: "covers")
try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
let artistNames = Dictionary(uniqueKeysWithValues: library.artists.map { ($0.id, $0.name) })

func draw(_ style: String, id: String, colors hexes: [String], title: String, artist: String, font: String) -> (CGContext) -> Void {
    { c in
        var random = Seeded(id)
        let colors = hexes.map { color($0) }
        switch style {
        case "sunset": sunset(c, colors, &random)
        case "waves": waves(c, colors, &random)
        case "glow": glow(c, colors, &random)
        case "type": typeCover(c, colors, &random, title: title, artist: artist, font: font)
        case "stripes": stripes(c, colors, &random, title: title, font: font)
        case "grid": grid(c, colors, &random)
        case "blobs": blobs(c, colors, &random)
        case "rings": rings(c, colors, &random)
        case "orbit": orbit(c, colors, &random)
        default: playlist(c, colors, &random, title: title)
        }
    }
}

for album in library.albums {
    render(album.id, into: covers, draw: draw(album.style, id: album.id, colors: album.colors, title: album.name,
                                              artist: artistNames[album.artist] ?? "", font: album.font))
}

for artist in library.artists {
    render(artist.id, into: covers, draw: draw(artist.style, id: "artist-" + artist.id, colors: artist.colors,
                                               title: artist.name, artist: artist.name, font: "AvenirNext-Bold"))
}

for list in library.playlists {
    render(list.id, into: covers, draw: draw(list.style, id: list.id, colors: list.colors, title: list.name,
                                             artist: "", font: "AvenirNext-Heavy"))
}

render(library.profile.id, into: covers) { c in
    var random = Seeded(library.profile.id)
    avatar(c, name: library.profile.name, &random)
}

print("Wrote \(library.albums.count + library.artists.count + library.playlists.count + 1) pictures to \(covers.path)")
