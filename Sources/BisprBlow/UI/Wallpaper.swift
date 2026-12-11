import AppKit
import SwiftUI

// The picture a theme puts behind the sidebar's foot and the Dictionary panel. Built-in themes
// paint theirs in code; a custom theme brings a photo. Either way the surfaces ask the palette for
// an `NSImage` and draw whatever comes back, so they never know which kind it was.
enum Wallpaper: Hashable {
    case mesh(Mesh)
    case photo(URL)
}

// A 3x3 mesh gradient. Two sets of nine colours: the sidebar's sits under ink at low opacity and can
// be as bright as the theme likes; the panel's carries white text and stays dark. The centre point is
// pulled off-middle per theme so no two meshes share a shape.
struct Mesh: Hashable {
    let name: String
    let center: UnitPoint
    let sidebar: [UInt32]
    let panel: [UInt32]
}

extension Palette {
    @MainActor var sidebarImage: NSImage? {
        switch wallpaper {
        case .mesh(let mesh): MeshArt.image(mesh, panel: false)
        case .photo(let url): Theme.photo(at: url)
        case nil: nil
        }
    }

    @MainActor var panelImage: NSImage? {
        switch wallpaper {
        case .mesh(let mesh): MeshArt.image(mesh, panel: true)
        case .photo(let url): Theme.photo(at: url)
        case nil: nil
        }
    }
}

// Rendered once to a bitmap rather than drawn live: the surfaces that show it take an image, and a
// mesh plus grain is not something to recompute every time a sidebar redraws.
struct MeshArt: View {
    let mesh: Mesh
    let panel: Bool

    var body: some View {
        let c = mesh.center
        // Edge midpoints slide along their edge so the corners stay pinned and nothing tears.
        let points: [SIMD2<Float>] = [
            [0, 0], [Float(c.x) * 0.9 + 0.05, 0], [1, 0],
            [0, Float(c.y)], [Float(c.x), Float(c.y)], [1, 1 - Float(c.y)],
            [0, 1], [1 - Float(c.x), 1], [1, 1],
        ]
        MeshGradient(width: 3, height: 3, points: points,
                     colors: (panel ? mesh.panel : mesh.sidebar).map { Color(hex: $0) },
                     smoothsColors: true)
            .overlay(Motif(name: mesh.name, panel: panel))
            .overlay(Grain())
    }

    // Each built-in look's own shapes over its mesh, so the picture is a place and not just a glow.
    // The calm themes keep them faint: the sidebar fades this in under nothing but empty rail, and
    // the panel carries white text on its left, so shapes there crowd to the right. Unhinged does
    // not keep anything faint. Seeded, so a render is the same picture every time.
    private struct Motif: View {
        let name: String
        let panel: Bool

        var body: some View {
            Canvas { context, size in
                var random = Seeded(name.utf8.reduce(7) { $0 &* 31 &+ UInt64($1) })
                switch name {
                case "tide": tide(&context, size, &random)
                case "dune": dune(&context, size, &random)
                case "aurora": aurora(&context, size, &random)
                case "unhinged": unhinged(&context, size, &random)
                default: break
                }
            }
        }

        // Where shapes may go across the width: the whole of it in the sidebar, the right part of
        // the panel, clear of its text.
        private func x(_ unit: Double, _ size: CGSize) -> Double {
            panel ? size.width * (0.55 + unit * 0.45) : size.width * unit
        }

        private func tide(_ c: inout GraphicsContext, _ size: CGSize, _ r: inout Seeded) {
            let w = size.width, h = size.height
            // Swells stacked toward the bottom, each a little brighter, with a crest line on top.
            for band in 0..<5 {
                let base = h * (0.42 + Double(band) * 0.12)
                let amp = h * (0.035 + Double(band) * 0.008)
                let phase = r.next() * .pi * 2
                let length = w / (1.2 + Double(band) * 0.35)
                var crest = Path()
                for step in 0...80 {
                    let px = w * Double(step) / 80
                    let py = base + sin(px / length * .pi * 2 + phase) * amp
                    step == 0 ? crest.move(to: CGPoint(x: px, y: py)) : crest.addLine(to: CGPoint(x: px, y: py))
                }
                var body = crest
                body.addLine(to: CGPoint(x: w, y: h))
                body.addLine(to: CGPoint(x: 0, y: h))
                body.closeSubpath()
                c.fill(body, with: .color(Color(hex: 0x7FE6FF).opacity(panel ? 0.05 : 0.08)))
                c.stroke(crest, with: .color(Color(hex: 0xBFF4FF).opacity(panel ? 0.16 : 0.28)),
                         lineWidth: panel ? 1.5 : 2)
            }
            // Bubbles rising through the upper water.
            for _ in 0..<(panel ? 14 : 22) {
                let radius = 2 + r.next() * (panel ? 9 : 11)
                let center = CGPoint(x: x(r.next(), size), y: h * (0.12 + r.next() * 0.5))
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                c.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(panel ? 0.2 : 0.32)), lineWidth: 1.5)
                let glint = CGRect(x: center.x - radius * 0.45, y: center.y - radius * 0.55,
                                   width: radius * 0.4, height: radius * 0.4)
                c.fill(Path(ellipseIn: glint), with: .color(.white.opacity(panel ? 0.25 : 0.4)))
            }
        }

        private func dune(_ c: inout GraphicsContext, _ size: CGSize, _ r: inout Seeded) {
            let w = size.width, h = size.height
            // A low sun with a halo, sitting behind the far dune.
            let sun = CGPoint(x: x(0.68, size), y: h * 0.4)
            let radius = min(w, h) * (panel ? 0.2 : 0.14)
            c.fill(Path(ellipseIn: CGRect(x: sun.x - radius * 2, y: sun.y - radius * 2,
                                          width: radius * 4, height: radius * 4)),
                   with: .radialGradient(Gradient(colors: [Color(hex: 0xFFE9C4).opacity(panel ? 0.25 : 0.55), .clear]),
                                         center: sun, startRadius: radius * 0.8, endRadius: radius * 2))
            c.fill(Path(ellipseIn: CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2)),
                   with: .color(Color(hex: 0xFFEBC8).opacity(panel ? 0.35 : 0.85)))
            // Three ridges, far to near, each darker and higher in contrast.
            let tones: [UInt32] = panel ? [0xC8784A, 0x9A4A2A, 0x5A2618] : [0xF0C49A, 0xE29A6C, 0xCC7048]
            for (layer, tone) in tones.enumerated() {
                let base = h * (0.5 + Double(layer) * 0.14)
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: base + r.next() * h * 0.05))
                var px = 0.0
                while px < w {
                    let span = w * (0.35 + r.next() * 0.3)
                    let peak = base - h * (0.06 + r.next() * 0.08)
                    ridge.addQuadCurve(to: CGPoint(x: px + span, y: base + r.next() * h * 0.05),
                                       control: CGPoint(x: px + span * (0.3 + r.next() * 0.3), y: peak))
                    px += span
                }
                var body = ridge
                body.addLine(to: CGPoint(x: w, y: h))
                body.addLine(to: CGPoint(x: 0, y: h))
                body.closeSubpath()
                c.fill(body, with: .color(Color(hex: tone).opacity(panel ? 0.45 : 0.6)))
                c.stroke(ridge, with: .color(Color(hex: 0xFFF3E0).opacity(panel ? 0.12 : 0.45)), lineWidth: 1.5)
            }
            // Wind-blown grains.
            for _ in 0..<160 {
                let dot = CGRect(x: r.next() * w, y: h * (0.45 + r.next() * 0.55), width: 2, height: 2)
                c.fill(Path(ellipseIn: dot), with: .color(Color(hex: 0x6B3A22).opacity(0.12 + r.next() * 0.12)))
            }
        }

        private func aurora(_ c: inout GraphicsContext, _ size: CGSize, _ r: inout Seeded) {
            let w = size.width, h = size.height
            // Stars first, so the ribbons pass in front of them.
            for i in 0..<(panel ? 50 : 60) {
                let p = CGPoint(x: x(r.next(), size), y: r.next() * h * 0.8)
                let a = 0.25 + r.next() * 0.5
                if i.isMultiple(of: 9) {
                    c.fill(sparkle(at: p, radius: 5 + r.next() * 4, rotation: 0), with: .color(.white.opacity(a)))
                } else {
                    let d = 1 + r.next() * 2
                    c.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: d, height: d)), with: .color(.white.opacity(a)))
                }
            }
            // Sweeping curtains, blurred so they glow rather than sit flat.
            var glow = c
            glow.addFilter(.blur(radius: panel ? 14 : 10))
            let colors: [UInt32] = [0x4FE0C4, 0x8E6BFF, 0x2FB8A6]
            for (i, hex) in colors.enumerated() {
                var ribbon = Path()
                let y0 = h * (0.25 + Double(i) * 0.18)
                ribbon.move(to: CGPoint(x: x(0, size) - 40, y: y0 + h * 0.2))
                ribbon.addCurve(to: CGPoint(x: x(1, size) + 40, y: y0 - h * 0.05),
                                control1: CGPoint(x: x(0.3, size), y: y0 - h * (0.25 + r.next() * 0.2)),
                                control2: CGPoint(x: x(0.7, size), y: y0 + h * (0.2 + r.next() * 0.2)))
                glow.stroke(ribbon, with: .color(Color(hex: hex).opacity(panel ? 0.3 : 0.42)),
                            style: StrokeStyle(lineWidth: 24 + Double(i) * 10, lineCap: .round))
                c.stroke(ribbon, with: .color(Color(hex: hex).opacity(panel ? 0.25 : 0.4)), lineWidth: 1.5)
            }
        }

        // Soft masses with no edges and no outlines, overlapping in odd blend modes so each one
        // changes the colour of whatever it sits on. One melted form drips off the top, a void is
        // cut out of a second, and stretched smears cross the lot. Nothing here is a recognisable
        // shape on purpose: a sticker reads as a party, a mass with no name reads as strange.
        private func unhinged(_ c: inout GraphicsContext, _ size: CGSize, _ r: inout Seeded) {
            let w = size.width, h = size.height
            let m = min(w, h)
            func layer(_ blend: GraphicsContext.BlendMode, blur: Double, opacity: Double,
                       _ draw: (inout GraphicsContext) -> Void) {
                var g = c
                g.blendMode = blend
                g.opacity = opacity
                if blur > 0 { g.addFilter(.blur(radius: blur)) }
                g.drawLayer { l in draw(&l) }
            }

            // A huge, barely-there bruise that tints one side of the field.
            let bruise = CGPoint(x: x(panel ? 0.75 : 0.18, size), y: h * 0.78)
            layer(panel ? .screen : .multiply, blur: m * 0.12, opacity: panel ? 0.55 : 0.6) { l in
                let shape = organic(at: bruise, radius: m * 0.5, lobes: 6, wobble: 0.35,
                                    stretch: CGSize(width: 1.5, height: 0.8), rotation: -0.4, random: &r)
                l.fill(shape, with: .color(Color(hex: panel ? 0x5B1BFF : 0xB28CFF)))
            }

            // An acid glow pressed against the edge, half off the picture.
            let acid = CGPoint(x: x(panel ? 1.0 : 0.95, size), y: h * (panel ? 0.85 : 0.9))
            layer(panel ? .screen : .hardLight, blur: m * 0.08, opacity: panel ? 0.6 : 0.75) { l in
                let shape = organic(at: acid, radius: m * 0.32, lobes: 6, wobble: 0.3,
                                    stretch: CGSize(width: 1.4, height: 0.9), rotation: 0.3, random: &r)
                l.fill(shape, with: .color(Color(hex: 0xD4FF3A)))
            }

            // The melted mass: one lumpy body redrawn again and again as it slides down and narrows,
            // so it reads as something smeared while wet rather than as a shape.
            let melt = CGPoint(x: x(panel ? 0.66 : 0.66, size), y: h * 0.2)
            layer(panel ? .screen : .multiply, blur: 2.5, opacity: panel ? 0.85 : 0.9) { l in
                let body = organic(at: .zero, radius: m * 0.2, lobes: 11, wobble: 0.38,
                                   stretch: CGSize(width: 1.3, height: 0.7), rotation: 0.2, random: &r)
                let copies = 36
                for k in (0..<copies).reversed() {
                    let t = Double(k) / Double(copies - 1)
                    let squeeze = 1 - t * 0.55
                    let place = CGAffineTransform(scaleX: squeeze, y: 1 + t * 0.4)
                        .concatenating(CGAffineTransform(translationX: melt.x + sin(t * 5.5) * m * 0.05 * t,
                                                         y: melt.y + t * h * 0.62))
                    let hex: UInt32 = t < 0.55 ? (panel ? 0x9D2BFF : 0x8A5CFF) : 0xFF6A3D
                    l.fill(body.applying(place),
                           with: .color(Color(hex: hex).opacity(k == 0 ? 1 : 0.11 * (1 - t))))
                }
            }

            // A fleshy mass with a void eaten out of it, inverting what shows through the hole.
            let flesh = CGPoint(x: x(panel ? 0.8 : 0.3, size), y: h * (panel ? 0.35 : 0.42))
            layer(panel ? .screen : .multiply, blur: 5, opacity: panel ? 0.7 : 0.9) { l in
                var shape = organic(at: flesh, radius: m * 0.3, lobes: 7, wobble: 0.25,
                                    stretch: CGSize(width: 0.85, height: 1.25), rotation: 0.6, random: &r)
                shape.addPath(organic(at: CGPoint(x: flesh.x + m * 0.08, y: flesh.y - m * 0.08),
                                      radius: m * 0.13, lobes: 5, wobble: 0.4,
                                      stretch: CGSize(width: 1.6, height: 0.7), rotation: -0.3, random: &r))
                l.fill(shape, with: .radialGradient(
                    Gradient(colors: [Color(hex: panel ? 0xD4128A : 0xFF7FA8), Color(hex: panel ? 0x8B0055 : 0xFFB3C7).opacity(0.5),
                                      Color(hex: panel ? 0x8B0055 : 0xFFB3C7).opacity(0)]),
                    center: flesh, startRadius: m * 0.05, endRadius: m * 0.45),
                       style: FillStyle(eoFill: true))
            }

            // The clash: one small, hard-lit orange-red seed sitting where nothing else is.
            let seed = CGPoint(x: x(panel ? 0.5 : 0.84, size), y: h * (panel ? 0.72 : 0.64))
            layer(panel ? .screen : .hardLight, blur: m * 0.01, opacity: 0.9) { l in
                let shape = organic(at: seed, radius: m * 0.08, lobes: 5, wobble: 0.2,
                                    stretch: CGSize(width: 1.8, height: 0.6), rotation: -0.5, random: &r)
                l.fill(shape, with: .radialGradient(
                    Gradient(colors: [Color(hex: 0xFF4A1C), Color(hex: 0xFF4A1C).opacity(0)]),
                    center: seed, startRadius: 0, endRadius: m * 0.12))
            }

            // Stretched smears, as if the picture was dragged sideways while it was still wet.
            layer(panel ? .plusLighter : .difference, blur: 1.5, opacity: panel ? 0.22 : 0.35) { l in
                for _ in 0..<(panel ? 5 : 7) {
                    let y = h * (0.15 + r.next() * 0.75)
                    let x0 = x(r.next() * 0.4, size)
                    let length = w * (0.3 + r.next() * 0.6)
                    let thick = 2 + r.next() * (panel ? 6 : 10)
                    let rect = CGRect(x: x0, y: y, width: length, height: thick)
                    l.fill(Path(ellipseIn: rect), with: .linearGradient(
                        Gradient(colors: [.clear, Color(hex: 0xD4FF3A), .clear]),
                        startPoint: CGPoint(x: rect.minX, y: y), endPoint: CGPoint(x: rect.maxX, y: y)))
                }
            }

            // Coarse print grain over the masses only, heavier than the shared grain.
            layer(.overlay, blur: 0, opacity: panel ? 0.3 : 0.4) { l in
                for i in 0..<Int(w * h / 6) {
                    let rect = CGRect(x: r.next() * w, y: r.next() * h, width: 1, height: 1)
                    l.fill(Path(rect), with: .color(i.isMultiple(of: 2) ? .white.opacity(0.35) : .black.opacity(0.35)))
                }
            }
        }

        // A closed lumpy outline: points on a circle at random distances, smoothed through their
        // midpoints, then stretched and turned.
        private func organic(at center: CGPoint, radius: Double, lobes: Int, wobble: Double,
                             stretch: CGSize, rotation: Double, random r: inout Seeded) -> Path {
            let corners = (0..<lobes).map { k -> CGPoint in
                let angle = Double(k) / Double(lobes) * .pi * 2
                let length = radius * (1 - wobble + r.next() * wobble * 2)
                return CGPoint(x: cos(angle) * length, y: sin(angle) * length)
            }
            func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
            var path = Path()
            path.move(to: mid(corners[lobes - 1], corners[0]))
            for k in 0..<lobes {
                path.addQuadCurve(to: mid(corners[k], corners[(k + 1) % lobes]), control: corners[k])
            }
            path.closeSubpath()
            return path.applying(CGAffineTransform(scaleX: stretch.width, y: stretch.height)
                .concatenating(CGAffineTransform(rotationAngle: rotation))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y)))
        }

        private func star(at center: CGPoint, radius: Double, points: Int, inner: Double,
                          rotation: Double) -> Path {
            var path = Path()
            for k in 0..<(points * 2) {
                let angle = Double(k) * .pi / Double(points) + rotation - .pi / 2
                let length = k.isMultiple(of: 2) ? radius : radius * inner
                let p = CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
                k == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.closeSubpath()
            return path
        }

        private func sparkle(at center: CGPoint, radius: Double, rotation: Double) -> Path {
            star(at: center, radius: radius, points: 4, inner: 0.28, rotation: rotation)
        }
    }

    // Same generator as `Grain`, as a value so the motifs can share one sequence.
    private struct Seeded {
        var seed: UInt64
        init(_ seed: UInt64) { self.seed = seed }
        mutating func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
    }

    // Film grain at a few percent. Without it a gradient this large bands on an 8-bit panel and reads
    // as a default rather than a picture. Seeded, so every render is the same picture.
    private struct Grain: View {
        var body: some View {
            Canvas { context, size in
                var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
                func next() -> Double {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    return Double(seed >> 11) / Double(1 << 53)
                }
                let count = Int(size.width * size.height / 14)
                for i in 0..<count {
                    let rect = CGRect(x: next() * size.width, y: next() * size.height, width: 1, height: 1)
                    let tone: Color = i.isMultiple(of: 2) ? .white : .black
                    context.fill(Path(rect), with: .color(tone.opacity(0.035 + next() * 0.03)))
                }
            }
        }
    }

    private nonisolated(unsafe) static var cache: [String: NSImage] = [:]

    @MainActor static func image(_ mesh: Mesh, panel: Bool) -> NSImage? {
        let key = "\(mesh.name).\(panel ? "panel" : "sidebar")"
        if let hit = cache[key] { return hit }
        let size = panel ? CGSize(width: 960, height: 360) : CGSize(width: 500, height: 400)
        let renderer = ImageRenderer(content: MeshArt(mesh: mesh, panel: panel)
            .frame(width: size.width, height: size.height))
        renderer.scale = 2
        let image = renderer.nsImage
        cache[key] = image
        return image
    }
}
