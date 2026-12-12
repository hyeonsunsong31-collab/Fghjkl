import Foundation

/// Composes the flat 2D cartoon style as vector operations: gradient skies, layered hills
/// and scenery, ink-outlined characters, bouncy effects. Draw with `FlatRaster` or Core Graphics.
public final class FlatRenderer {
    /// Rolling dunes: a slow swell plus noise (typed steps: Swift Playground's type-checker
    /// memory limit).
    private static func dunes(_ x: Double, seed: UInt64) -> Double {
        let swell: Double = 12 * (0.5 + 0.5 * sin(x / 40 + 1.3))
        let noise: Double = 6 * VideoNoise.value(x / 70, 0.2, seed: seed)
        return swell + noise
    }

    public let plan: VideoPlan
    public let width: Double
    public let height: Double
    /// Line weight unit: 1 at 720p.
    public let unit: Double
    public static let ink = VColor(hex: "#2A2333")

    public init(plan: VideoPlan, width: Int? = nil, height: Int? = nil) {
        self.plan = plan
        self.width = Double(width ?? plan.width)
        self.height = Double(height ?? plan.height)
        unit = Swift.min(self.width, self.height) / 720
    }

    public func render(at t: Double) -> FlatCanvas {
        render(VideoFrame.make(plan, at: t))
    }

    public func render(_ frame: VideoFrame) -> FlatCanvas {
        let canvas = FlatCanvas(width: width, height: height)
        let cam: StageCamera = frame.flatCamera(width: width, height: height, maxPitch: 9)
        let look: EnvironmentLook = frame.look
        let setting: String = frame.shot.setting
        let night: Bool = frame.shot.timeOfDay == "night"
        let seed: UInt64 = frame.shot.sceneSeed
        let planetInCast: Bool = frame.actors.contains { $0.track.kind == "planet" }
        sky(canvas, cam: cam, look: look, setting: setting, night: night, time: frame.time, seed: seed, planet: !planetInCast)
        backdrop(canvas, cam: cam, look: look, setting: setting, night: night, time: frame.time, seed: seed)
        ground(canvas, cam: cam, look: look, setting: setting, time: frame.time, seed: seed, frame: frame)

        // Scenery props and the cast, back to front.
        var items: [(depth: Double, draw: () -> Void)] = []
        for prop in props(cam: cam, frame: frame, setting: setting, seed: seed) {
            guard let sp = cam.project(prop.position) else { continue }
            items.append((sp.depth, { [unowned self] in self.drawProp(canvas, prop: prop, at: sp, look: look, time: frame.time) }))
        }
        for actor in frame.actors {
            guard let sp = cam.project(actor.pose.position) else { continue }
            items.append((sp.depth, { [unowned self] in self.drawActor(canvas, actor: actor, at: sp, cam: cam, look: look, frame: frame) }))
        }
        items.sort { $0.depth > $1.depth }
        for item in items { item.draw() }

        particles(canvas, cam: cam, frame: frame)
        grade(canvas, frame: frame, night: night)
        return canvas
    }

    // MARK: Sky

    private func sky(_ c: FlatCanvas, cam: StageCamera, look: EnvironmentLook, setting: String, night: Bool, time: Double, seed: UInt64, planet: Bool) {
        let horizon: Double = cam.horizonY
        let bottom: Double = Swift.max(horizon, height * 0.3)
        c.rect(0, 0, width, height, .linear(look.skyTop, look.skyHorizon, FP(0, 0), FP(0, bottom)))
        if setting == "room" || setting == "dungeon" { return }
        if look.underwater {
            for k in 0..<6 {
                let x: Double = width * (Double(k) * 0.19 - 0.05) + sin(time * 0.5 + Double(k)) * 20 * unit
                c.fill([FP(x, 0), FP(x + 40 * unit, 0), FP(x + 150 * unit, height), FP(x + 70 * unit, height)], VColor.white.withAlpha(0.07))
            }
            return
        }
        if look.stars > 0.05 {
            var rng = VideoRandom(seed &+ 404)
            let n: Int = Int(140 * look.stars)
            for _ in 0..<n {
                let x: Double = rng.unit() * width
                let y: Double = rng.unit() * Swift.max(horizon, height * 0.4)
                let tw: Double = 0.5 + 0.5 * sin(time * rng.range(1.5, 4) + rng.unit() * 6)
                let s: Double = rng.range(1, 2.6) * unit
                if rng.chance(0.15) {
                    c.fill(FlatShapes.star(x, y, s * 2.4, s * 0.7, points: 4), VColor(1, 1, 0.92, tw))
                } else {
                    c.circle(x, y, s * 0.7, VColor(1, 1, 1, tw))
                }
            }
        }
        if setting == "space" {
            // Nebula clouds and a ringed planet.
            var rng = VideoRandom(seed &+ 9)
            for _ in 0..<5 {
                let x: Double = rng.unit() * width
                let y: Double = rng.unit() * height
                let r: Double = rng.range(120, 260) * unit
                c.fill(FlatShapes.ellipse(x, y, r, r * 0.6), .radial(VColor(hex: rng.chance(0.5) ? "#7A3FA0" : "#2D6BB5").withAlpha(0.22), VColor(0.1, 0.1, 0.3, 0), FP(x, y), r))
            }
            if planet {
                let px: Double = width * 0.24 - cam.scroll(depth: 5000)
                planetDisc(c, cx: px, cy: height * 0.7, r: height * 0.32, base: VColor(hex: "#D07A4A"), band: VColor(hex: "#F0C08A"), ring: true)
            }
            return
        }
        // Sun or moon.
        if look.showMoon || setting == "moon" {
            let mx: Double = width * 0.8
            let my: Double = Swift.max(horizon * 0.3, 60 * unit)
            if setting == "moon" {
                planetDisc(c, cx: mx, cy: my, r: 52 * unit, base: VColor(hex: "#3D7FD8"), band: VColor(hex: "#5DBB63"), ring: false)
            } else {
                let r: Double = 36 * unit
                c.fill(FlatShapes.ellipse(mx, my, r * 2.6, r * 2.6), .radial(VColor(hex: "#FFF6D8").withAlpha(0.25), VColor(1, 1, 1, 0), FP(mx, my), r * 2.6))
                var crescent: [FP] = []
                for i in 0...24 {
                    let a: Double = -Double.pi / 2 + Double(i) / 24 * Double.pi
                    crescent.append(FP(mx + cos(a) * r, my + sin(a) * r))
                }
                for i in stride(from: 24, through: 0, by: -1) {
                    let a: Double = -Double.pi / 2 + Double(i) / 24 * Double.pi
                    crescent.append(FP(mx + cos(a) * r * 0.35, my + sin(a) * r))
                }
                c.fill(crescent, VColor(hex: "#FFF4D0"))
            }
        } else if look.sunIntensity > 0.3 && look.sunElevation > -4 {
            let sx: Double = width * (0.74 - look.sunAzimuth / 500)
            let sy: Double = horizon - (look.sunElevation / 90) * horizon * 0.9
            if sy < horizon + 10 {
                let r: Double = (look.sunElevation < 12 ? 52 : 40) * unit
                c.fill(FlatShapes.ellipse(sx, sy, r * 3.2, r * 3.2), .radial(look.sunColor.withAlpha(0.45), look.sunColor.withAlpha(0), FP(sx, sy), r * 3.2))
                c.circle(sx, sy, r, look.sunColor.mixed(.white, 0.45))
            }
        }
        if look.clouds > 0.05 {
            var rng = VideoRandom(seed &+ 77)
            let n: Int = Int(2 + look.clouds * 6)
            for _ in 0..<n {
                let depth: Double = rng.range(300, 700)
                let span: Double = width * 1.6
                var x: Double = (rng.unit() * span - cam.scroll(depth: depth) + time * 6 * unit).truncatingRemainder(dividingBy: span)
                if x < -width * 0.2 { x += span }
                let y: Double = rng.range(height * 0.07, Swift.max(horizon * 0.6, height * 0.15))
                let s: Double = rng.range(26, 54) * unit
                cloud(c, x: x, y: y, s: s, look: look)
            }
        }
    }

    private func cloud(_ c: FlatCanvas, x: Double, y: Double, s: Double, look: EnvironmentLook) {
        let white: VColor = look.skyHorizon.mixed(.white, 0.75)
        let shade: VColor = white.mixed(look.skyTop, 0.18)
        c.fill(FlatShapes.roundedRect(x - s * 1.9, y, s * 3.8, s * 0.9, s * 0.45), shade)
        c.circle(x - s * 1.0, y + s * 0.15, s * 0.7, white)
        c.circle(x - s * 0.1, y - s * 0.2, s * 0.95, white)
        c.circle(x + s * 0.95, y + s * 0.1, s * 0.75, white)
        c.fill(FlatShapes.roundedRect(x - s * 1.7, y + s * 0.05, s * 3.4, s * 0.6, s * 0.3), white)
    }

    private func planetDisc(_ c: FlatCanvas, cx: Double, cy: Double, r: Double, base: VColor, band: VColor, ring: Bool) {
        if ring { c.fill(FlatShapes.ellipse(cx, cy, r * 1.75, r * 0.38, rotation: -0.15), VColor(hex: "#E8D3A8").withAlpha(0.55)) }
        c.circle(cx, cy, r, base)
        for k in 0..<4 {
            let y: Double = cy - r * 0.6 + Double(k) * r * 0.38
            let half: Double = (r * r - (y - cy) * (y - cy)).squareRoot()
            if half > 4 { c.fill(FlatShapes.ellipse(cx, y, half * 0.98, r * 0.07), band.withAlpha(0.6)) }
        }
        // Night side.
        var shadow: [FP] = []
        for i in 0...24 {
            let a: Double = -Double.pi / 2 + Double(i) / 24 * Double.pi
            shadow.append(FP(cx + cos(a) * r, cy + sin(a) * r))
        }
        for i in stride(from: 24, through: 0, by: -1) {
            let a: Double = -Double.pi / 2 + Double(i) / 24 * Double.pi
            shadow.append(FP(cx + cos(a) * r * 0.45, cy + sin(a) * r))
        }
        c.fill(shadow, VColor(0.05, 0.05, 0.15, 0.35))
        if ring {
            var front: [FP] = []
            for i in 0...30 {
                let a: Double = Double(i) / 30 * Double.pi
                let x: Double = cos(a) * r * 1.75
                let y: Double = sin(a) * r * 0.38
                front.append(FP(cx + x * cos(-0.15) - y * sin(-0.15), cy + x * sin(-0.15) + y * cos(-0.15)))
            }
            c.stroke(front, VColor(hex: "#F2E2BE"), width: r * 0.08)
        }
    }

    // MARK: Backdrops

    /// A filled band from a world-height profile at a depth down past the horizon.
    private func silhouette(_ c: FlatCanvas, cam: StageCamera, depth: Double, color: VColor, step: Double = 8,
                            baseY: Double = 0, profile: (Double) -> Double) {
        let z: Double = cam.eye.z - depth
        var pts: [FP] = []
        var x: Double = -step
        while x <= width + step {
            let wx: Double = cam.worldX(screenX: x, depth: depth)
            if let p = cam.project(P3(wx, baseY + profile(wx), z)) { pts.append(FP(x, p.y)) }
            x += step
        }
        guard let low = cam.project(P3(cam.eye.x, baseY - 60, z)) else { return }
        let bottom: Double = Swift.min(Swift.max(low.y, cam.horizonY + 2), height + 10)
        pts.append(FP(width + step, bottom))
        pts.append(FP(-step, bottom))
        c.fill(pts, color)
    }

    private func backdrop(_ c: FlatCanvas, cam: StageCamera, look: EnvironmentLook, setting: String, night: Bool, time: Double, seed: UInt64) {
        let far: VColor = look.distant.mixed(look.skyHorizon, 0.4)
        switch setting {
        case "room": room(c, cam: cam, look: look, night: night); return
        case "dungeon": dungeon(c, cam: cam, look: look, time: time); return
        case "space": return
        case "sky":
            silhouette(c, cam: cam, depth: 400, color: look.ground.mixed(look.skyHorizon, 0.3), baseY: -60) { (x: Double) -> Double in 8 * VideoNoise.fractal(x / 50, 0, octaves: 2, seed: seed) }
            return
        case "underwater":
            silhouette(c, cam: cam, depth: 120, color: look.distant) { (x: Double) -> Double in 10 * VideoNoise.ridged(x / 40, 0.5, octaves: 3, seed: seed) }
            silhouette(c, cam: cam, depth: 50, color: look.distant.mixed(look.ground, 0.25)) { (x: Double) -> Double in 4 * VideoNoise.fractal(x / 15, 1.5, octaves: 2, seed: seed) }
            return
        default: break
        }
        let tall: Bool = setting == "mountains" || setting == "snow"
        let farAmp: Double = tall ? 190 : (setting == "desert" || setting == "beach" || setting == "ocean" ? 45 : 95)
        if setting != "ocean" && setting != "beach" {
            silhouette(c, cam: cam, depth: 700, color: far) { (x: Double) -> Double in farAmp * (0.25 + 0.75 * VideoNoise.ridged(x / 280, 1.5, octaves: 3, seed: seed &+ 1)) }
            if tall {
                // Snow caps: the same ridge clipped near the top.
                let z: Double = cam.eye.z - 700
                var x: Double = -8
                var cap: [FP] = []
                var under: [FP] = []
                while x <= width + 8 {
                    let wx: Double = cam.worldX(screenX: x, depth: 700)
                    let top: Double = farAmp * (0.25 + 0.75 * VideoNoise.ridged(wx / 280, 1.5, octaves: 3, seed: seed &+ 1))
                    let line: Double = Swift.max(top - Swift.max(top - farAmp * 0.62, 0) * 0.55, farAmp * 0.62)
                    if let a = cam.project(P3(wx, top, z)), let b = cam.project(P3(wx, Swift.min(line, top), z)) {
                        cap.append(FP(x, a.y))
                        under.append(FP(x, b.y))
                    }
                    x += 8
                }
                c.fill(cap + under.reversed(), VColor(hex: "#F4F7FB").mixed(look.skyHorizon, 0.25))
            }
        } else {
            silhouette(c, cam: cam, depth: 1500, color: far) { (x: Double) -> Double in
                let n: Double = VideoNoise.value(x / 520, 3.3, seed: seed &+ 2)
                return n > 0.6 ? (n - 0.6) * 300 : 0
            }
        }
        if setting == "volcano" {
            let cx: Double = width * 0.6
            let top: Double = cam.horizonY - height * 0.42
            c.fill([FP(cx - width * 0.48, cam.horizonY + 2), FP(cx - width * 0.08, top), FP(cx + width * 0.08, top), FP(cx + width * 0.48, cam.horizonY + 2)], look.distant)
            let glow: Double = 0.6 + 0.4 * sin(time * 3)
            c.fill(FlatShapes.ellipse(cx, top, width * 0.12, width * 0.05), .radial(VColor(hex: "#FFB347").withAlpha(0.8 * glow), VColor(hex: "#FF6A2B").withAlpha(0), FP(cx, top), width * 0.12))
            c.fill([FP(cx - width * 0.08, top), FP(cx + width * 0.08, top), FP(cx + width * 0.03, top + height * 0.12), FP(cx - width * 0.05, top + height * 0.2)], VColor(hex: "#FF7A2B"))
            for k in 0..<5 {
                let a: Double = VideoMotion.fract(time * 0.1 + Double(k) * 0.2)
                c.circle(cx + a * 60 * unit, top - a * 180 * unit, (16 + a * 50) * unit, VColor(hex: "#5A4A4E").withAlpha(0.55 * (1 - a)))
            }
        }
        let mid: VColor = look.foliage.mixed(look.fog, 0.5)
        switch setting {
        case "city":
            skyline(c, cam: cam, depth: 220, look: look, night: night, seed: seed, scale: 1.3, tone: 0.75)
            skyline(c, cam: cam, depth: 70, look: look, night: night, seed: seed &+ 5, scale: 0.6, tone: 1.0)
        case "desert", "mars":
            silhouette(c, cam: cam, depth: 200, color: look.groundAlt.mixed(look.fog, 0.35), step: 10) { (x: Double) -> Double in Self.dunes(x, seed: seed) }
            silhouette(c, cam: cam, depth: 80, color: look.ground.mixed(look.groundAlt, 0.5), step: 10) { (x: Double) -> Double in 4 * (0.5 + 0.5 * sin(x / 17 + 0.4)) }
        case "ocean", "beach", "sky", "moon":
            break
        default:
            silhouette(c, cam: cam, depth: 240, color: mid, step: 10) { (x: Double) -> Double in (tall ? 40 : 18) * (0.3 + 0.7 * VideoNoise.fractal(x / 100, 4.5, octaves: 3, seed: seed &+ 3)) }
            silhouette(c, cam: cam, depth: 110, color: look.foliage.mixed(look.fog, 0.3).mixed(look.ground, 0.3), step: 10) { (x: Double) -> Double in 7 * (0.3 + 0.7 * VideoNoise.fractal(x / 50, 9.5, octaves: 2, seed: seed &+ 4)) }
        }
        switch setting {
        case "forest": treeRow(c, cam: cam, depth: 70, look: look, pines: false, snowy: false, seed: seed); treeRow(c, cam: cam, depth: 40, look: look, pines: true, snowy: false, seed: seed &+ 1)
        case "snow", "mountains": treeRow(c, cam: cam, depth: 60, look: look, pines: true, snowy: setting == "snow", seed: seed)
        case "lake", "meadow", "road": treeRow(c, cam: cam, depth: 90, look: look, pines: false, snowy: false, seed: seed)
        case "village":
            treeRow(c, cam: cam, depth: 110, look: look, pines: false, snowy: false, seed: seed)
            houseRow(c, cam: cam, depth: 45, look: look, night: night, seed: seed)
        case "castle":
            treeRow(c, cam: cam, depth: 140, look: look, pines: false, snowy: false, seed: seed)
            castleBackdrop(c, cam: cam, at: P3(cam.eye.x * 0.6, 0, cam.eye.z - 70), look: look, night: night, time: time)
        default: break
        }
    }

    private func treeRow(_ c: FlatCanvas, cam: StageCamera, depth: Double, look: EnvironmentLook, pines: Bool, snowy: Bool, seed: UInt64) {
        let z: Double = cam.eye.z - depth
        let spacing: Double = 5
        let left: Double = cam.worldX(screenX: -40, depth: depth)
        let right: Double = cam.worldX(screenX: width + 40, depth: depth)
        var cell: Int = Int((left / spacing).rounded(.down))
        let last: Int = Int((right / spacing).rounded(.up))
        let fogK: Double = (1 - exp(-depth * look.fogDensity * 0.01)).clamped(0, 0.7)
        let leaf: VColor = look.foliage.mixed(look.fog, fogK)
        let dark: VColor = leaf.scaled(0.85)
        let trunk: VColor = VColor(hex: "#7A4E33").mixed(look.fog, fogK)
        while cell <= last {
            let x: Double = (Double(cell) + VideoRandom.hash(cell, 7, seed) * 0.7) * spacing
            let h: Double = 7 + VideoRandom.hash(cell, 9, seed) * 6
            if let base = cam.project(P3(x, 0, z)), let top = cam.project(P3(x, h, z)) {
                let hp: Double = base.y - top.y
                if pines {
                    for k in 0..<3 {
                        let y0: Double = top.y + hp * (Double(k) * 0.22)
                        let w: Double = hp * (0.18 + Double(k) * 0.08)
                        c.fill([FP(base.x, y0), FP(base.x + w, y0 + hp * 0.36), FP(base.x - w, y0 + hp * 0.36)], k % 2 == 0 ? dark : leaf)
                        if snowy { c.fill([FP(base.x, y0), FP(base.x + w * 0.35, y0 + hp * 0.1), FP(base.x - w * 0.35, y0 + hp * 0.1)], VColor(hex: "#F4F7FB")) }
                    }
                    c.rect(base.x - hp * 0.03, base.y - hp * 0.12, hp * 0.06, hp * 0.12, trunk)
                } else {
                    c.rect(base.x - hp * 0.04, base.y - hp * 0.45, hp * 0.08, hp * 0.45, trunk)
                    c.circle(base.x - hp * 0.12, top.y + hp * 0.35, hp * 0.22, dark)
                    c.circle(base.x + hp * 0.12, top.y + hp * 0.33, hp * 0.22, dark)
                    c.circle(base.x, top.y + hp * 0.22, hp * 0.25, leaf)
                }
            }
            cell += 1
        }
    }

    private func skyline(_ c: FlatCanvas, cam: StageCamera, depth: Double, look: EnvironmentLook, night: Bool, seed: UInt64, scale: Double, tone: Double) {
        let z: Double = cam.eye.z - depth
        let spacing: Double = 16 * scale
        let left: Double = cam.worldX(screenX: -60, depth: depth)
        let right: Double = cam.worldX(screenX: width + 60, depth: depth)
        var cell: Int = Int((left / spacing).rounded(.down))
        let last: Int = Int((right / spacing).rounded(.up))
        let palette: [String] = ["#8C9BB0", "#A3AFC2", "#7D8CA3", "#B5A99A", "#9AA5B8"]
        while cell <= last {
            let w: Double = spacing * (0.65 + VideoRandom.hash(cell, 1, seed) * 0.3)
            let h: Double = (16 + VideoRandom.hash(cell, 2, seed) * 50) * scale
            let x: Double = Double(cell) * spacing
            if let a = cam.project(P3(x, h, z)), let b = cam.project(P3(x + w, 0, z)) {
                var body: VColor = VColor(hex: palette[abs(cell) % palette.count]).mixed(look.fog, 0.35 * (1.1 - tone)).scaled(tone)
                if night { body = body.scaled(0.45).mixed(VColor(hex: "#1C2440"), 0.4) }
                let bw: Double = b.x - a.x
                let bh: Double = b.y - a.y
                c.fill(FlatShapes.roundedRect(a.x, a.y, bw, bh, 2 * unit), body)
                c.rect(a.x, a.y, bw, Swift.max(3 * unit, bh * 0.03), body.scaled(0.85))
                // Windows: a strip per floor cut into panes by the wall between columns
                // (a few ops per building instead of one per window).
                let cols: Int = Swift.max(2, Swift.min(Int(bw / (14 * unit)), 8))
                let rows: Int = Swift.max(2, Swift.min(Int(bh / (18 * unit)), 14))
                let colW: Double = bw / Double(cols)
                let rowH: Double = bh / Double(rows)
                let ww: Double = colW * 0.5
                let wh: Double = rowH * 0.45
                if ww > 1.5 && wh > 1.5 {
                    let glass: VColor = night ? body.scaled(0.6) : body.mixed(look.skyHorizon, 0.45)
                    for rr in 0..<rows {
                        c.rect(a.x + colW * 0.25, a.y + (Double(rr) + 0.3) * rowH, bw - colW * 0.5, wh, glass)
                    }
                    for cc in 0..<(cols - 1) {
                        c.rect(a.x + (Double(cc) + 0.75) * colW, a.y, colW * 0.5, bh, body)
                    }
                    if night {
                        var lit: Int = 0
                        for rr in 0..<rows where lit < 10 {
                            for cc in 0..<cols where VideoRandom.hash(cell * 31 + cc, rr, seed) < 0.22 {
                                c.rect(a.x + (Double(cc) + 0.25) * colW, a.y + (Double(rr) + 0.3) * rowH, ww, wh, VColor(hex: "#FFD978"))
                                lit += 1
                            }
                        }
                    }
                }
            }
            cell += 1
        }
    }

    private func houseRow(_ c: FlatCanvas, cam: StageCamera, depth: Double, look: EnvironmentLook, night: Bool, seed: UInt64) {
        let z: Double = cam.eye.z - depth
        let spacing: Double = 14
        let left: Double = cam.worldX(screenX: -60, depth: depth)
        let right: Double = cam.worldX(screenX: width + 60, depth: depth)
        var cell: Int = Int((left / spacing).rounded(.down))
        let last: Int = Int((right / spacing).rounded(.up))
        let walls: [String] = ["#F2E6D0", "#F6D7B0", "#E9EEF2", "#F3D6D6"]
        let roofs: [String] = ["#C0504D", "#4F6EAF", "#7A5C99", "#3E8E7E"]
        while cell <= last {
            if VideoRandom.hash(cell, 3, seed) < 0.75 {
                let x: Double = Double(cell) * spacing + VideoRandom.hash(cell, 4, seed) * 4
                let w: Double = 6 + VideoRandom.hash(cell, 5, seed) * 3
                let h: Double = 4 + VideoRandom.hash(cell, 6, seed) * 2
                if let a = cam.project(P3(x, h, z)), let b = cam.project(P3(x + w, 0, z)), let top = cam.project(P3(x + w / 2, h + 3.5, z)) {
                    let wall: VColor = VColor(hex: walls[abs(cell) % walls.count]).mixed(look.fog, 0.2)
                    let roof: VColor = VColor(hex: roofs[abs(cell / 2) % roofs.count]).mixed(look.fog, 0.2)
                    c.rect(a.x, a.y, b.x - a.x, b.y - a.y, wall)
                    c.fill([FP(a.x - 4 * unit, a.y + 2 * unit), FP(top.x, top.y), FP(b.x + 4 * unit, a.y + 2 * unit)], roof)
                    let win: VColor = night ? VColor(hex: "#FFD36B") : VColor(hex: "#9FD3EE")
                    let ww: Double = (b.x - a.x) * 0.18
                    c.rect(a.x + ww * 0.8, a.y + (b.y - a.y) * 0.25, ww, ww, win)
                    c.rect(b.x - ww * 1.8, a.y + (b.y - a.y) * 0.25, ww, ww, win)
                    c.rect((a.x + b.x) / 2 - ww * 0.5, b.y - (b.y - a.y) * 0.45, ww, (b.y - a.y) * 0.45, VColor(hex: "#8B5A3C"))
                }
            }
            cell += 1
        }
    }

    private func castleBackdrop(_ c: FlatCanvas, cam: StageCamera, at p: P3, look: EnvironmentLook, night: Bool, time: Double) {
        guard let base = cam.project(p) else { return }
        let k: Double = base.scale
        let stone: VColor = VColor(hex: "#BDB6AC").mixed(look.fog, 0.25)
        let shade: VColor = stone.scaled(0.85)
        let roof: VColor = VColor(hex: "#4A62B5").mixed(look.fog, 0.2)
        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ col: VColor) {
            c.rect(base.x + x * k, base.y - (y + h) * k, w * k, h * k, col)
        }
        func cone(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            c.fill([FP(base.x + (x - w / 2) * k, base.y - y * k), FP(base.x + x * k, base.y - (y + h) * k), FP(base.x + (x + w / 2) * k, base.y - y * k)], roof)
            c.stroke([FP(base.x + x * k, base.y - (y + h) * k), FP(base.x + x * k, base.y - (y + h + 2.5) * k)], FlatRenderer.ink, width: Swift.max(1, 0.2 * k))
            let wave: Double = sin(time * 4) * 0.3
            c.fill([FP(base.x + x * k, base.y - (y + h + 2.5) * k), FP(base.x + (x + 1.8) * k, base.y - (y + h + 2.0 + wave) * k), FP(base.x + x * k, base.y - (y + h + 1.6) * k)], VColor(hex: "#E8413B"))
        }
        rect(-14, 0, 28, 10, stone)
        for i in 0..<7 { rect(-14 + Double(i) * 4.2, 10, 2.1, 1.6, stone) }
        for tx in [-17.0, 12.0] {
            rect(tx, 0, 5, 16, shade)
            cone(tx + 2.5, 16, 6.2, 6)
        }
        rect(-3.5, 0, 7, 20, stone)
        cone(0, 20, 8.6, 8)
        let window: VColor = night ? VColor(hex: "#FFD36B") : VColor(hex: "#2A2833")
        rect(-1.8, 0, 3.6, 5.5, VColor(hex: "#4A3426"))
        rect(-0.8, 13, 1.6, 2.4, window)
        rect(-15.3, 10, 1.4, 2, window)
        rect(13.8, 10, 1.4, 2, window)
    }

    private func room(_ c: FlatCanvas, cam: StageCamera, look: EnvironmentLook, night: Bool) {
        let floorY: Double = cam.horizonY
        c.rect(0, 0, width, floorY, look.skyTop)
        let stripeW: Double = 40 * unit
        let off: Double = cam.scroll(depth: 6).truncatingRemainder(dividingBy: stripeW * 2)
        var x: Double = -off - stripeW * 2
        while x < width {
            c.rect(x, 0, stripeW, floorY, look.skyTop.mixed(look.distant, 0.25))
            x += stripeW * 2
        }
        c.rect(0, floorY - 18 * unit, width, 18 * unit, VColor(hex: "#9C6B45"))
        let wx: Double = width * 0.58 - cam.scroll(depth: 6).truncatingRemainder(dividingBy: width * 1.4)
        let wy: Double = floorY * 0.18
        let ww: Double = width * 0.2
        let wh: Double = floorY * 0.48
        c.fill(FlatShapes.roundedRect(wx - 8 * unit, wy - 8 * unit, ww + 16 * unit, wh + 16 * unit, 6 * unit), VColor(hex: "#F4F4F0"))
        let skyA: VColor = night ? VColor(hex: "#0B1430") : VColor(hex: "#7EC3F2")
        let skyB: VColor = night ? VColor(hex: "#2A3866") : VColor(hex: "#D7F0FF")
        c.rect(wx, wy, ww, wh, .linear(skyA, skyB, FP(0, wy), FP(0, wy + wh)))
        c.rect(wx + ww / 2 - 3 * unit, wy, 6 * unit, wh, VColor(hex: "#F4F4F0"))
        c.rect(wx, wy + wh / 2 - 3 * unit, ww, 6 * unit, VColor(hex: "#F4F4F0"))
        let px: Double = wx - ww * 1.1
        c.rect(px, wy + 20 * unit, ww * 0.55, wh * 0.5, VColor(hex: "#C8962E"))
        c.rect(px + 6 * unit, wy + 26 * unit, ww * 0.55 - 12 * unit, wh * 0.5 - 12 * unit, VColor(hex: "#8CC8E8"))
        c.fill([FP(px + 6 * unit, wy + 14 * unit + wh * 0.5), FP(px + ww * 0.2, wy + wh * 0.25), FP(px + ww * 0.55 - 6 * unit, wy + 14 * unit + wh * 0.5)], VColor(hex: "#5E9E5A"))
    }

    private func dungeon(_ c: FlatCanvas, cam: StageCamera, look: EnvironmentLook, time: Double) {
        let floorY: Double = cam.horizonY
        c.rect(0, 0, width, floorY, VColor(hex: "#3E3846"))
        let bw: Double = 64 * unit
        let bh: Double = 30 * unit
        let off: Double = cam.scroll(depth: 10).truncatingRemainder(dividingBy: bw)
        var row: Int = 0
        var y: Double = floorY
        while y > -bh {
            var x: Double = -off - bw + (row % 2 == 0 ? 0 : bw / 2)
            while x < width + bw {
                c.fill(FlatShapes.roundedRect(x + 2 * unit, y - bh + 2 * unit, bw - 4 * unit, bh - 4 * unit, 4 * unit),
                       VColor(hex: "#4C4556").mixed(VColor(hex: "#3A3442"), VideoRandom.hash(Int(x / bw), row, 7)))
                x += bw
            }
            y -= bh
            row += 1
        }
        let spacing: Double = width * 0.42
        var tx: Double = -cam.scroll(depth: 10).truncatingRemainder(dividingBy: spacing) + spacing * 0.3
        while tx < width + 40 {
            let ty: Double = floorY * 0.38
            let flick: Double = 0.8 + 0.2 * sin(time * 13 + tx) * sin(time * 7.3)
            c.fill(FlatShapes.ellipse(tx, ty, 110 * unit * flick, 110 * unit * flick), .radial(VColor(hex: "#FFB45A").withAlpha(0.35), VColor(hex: "#FFB45A").withAlpha(0), FP(tx, ty), 110 * unit * flick))
            c.fill(FlatShapes.roundedRect(tx - 5 * unit, ty + 4 * unit, 10 * unit, 34 * unit, 3 * unit), VColor(hex: "#6B4A33"))
            c.fill(teardrop(tx, ty + 4 * unit, 14 * unit * flick), VColor(hex: "#FF8A2B"))
            c.fill(teardrop(tx, ty + 4 * unit, 7 * unit * flick), VColor(hex: "#FFE28A"))
            tx += spacing
        }
    }

    private func teardrop(_ x: Double, _ y: Double, _ r: Double) -> [FP] {
        var pts: [FP] = []
        for i in 0..<18 {
            let a: Double = Double(i) / 18 * 2 * Double.pi
            let k: Double = sin(a) < 0 ? 1 + (-sin(a)) * 0.9 : 1
            pts.append(FP(x + cos(a) * r * (sin(a) < 0 ? 1 - (-sin(a)) * 0.6 : 1), y + sin(a) * r * k - r * 0.2))
        }
        return pts
    }

    // MARK: Ground

    private func ground(_ c: FlatCanvas, cam: StageCamera, look: EnvironmentLook, setting: String, time: Double, seed: UInt64, frame: VideoFrame) {
        if setting == "space" { return }
        let horizon: Double = cam.horizonY
        guard horizon < height else { return }
        if setting == "sky" {
            var rng = VideoRandom(seed &+ 3)
            c.rect(0, horizon, width, height - horizon, .linear(look.skyHorizon, VColor(hex: "#F4F7FB"), FP(0, horizon), FP(0, height)))
            for k in 0..<14 {
                let depth: Double = 30 + Double(k) * 18
                guard let p = cam.project(P3(0, -20, cam.eye.z - depth)) else { continue }
                let r: Double = (40 + rng.unit() * 40) * unit * 30 / depth * 3
                let x: Double = (rng.unit() * width * 1.4 - cam.scroll(depth: depth) * 0.5).truncatingRemainder(dividingBy: width * 1.4)
                c.circle(x < -r ? x + width * 1.4 : x, p.y, r, VColor.white.withAlpha(0.9))
            }
            return
        }
        let groundTop: VColor = look.ground.mixed(look.fog, 0.35)
        var base: VColor = look.ground
        var alt: VColor = look.groundAlt
        if setting == "city" || setting == "dungeon" { base = look.groundAlt; alt = look.ground }
        if setting == "ocean" { base = look.water; alt = look.water.scaled(0.9) }
        c.rect(0, horizon, width, height - horizon + 1, .linear(groundTop, base.scaled(0.92), FP(0, horizon), FP(0, height)))
        // Bands across the ground (mown stripes, planks, flagstones) for depth.
        let leadZ: Double = frame.lead?.pose.position.z ?? 0
        let bandSize: Double = Swift.max((frame.lead.map { VideoKinds.height($0.track) } ?? 1) * 1.2, 0.5)
        var z: Double = leadZ + bandSize * 6
        var n: Int = 0
        while z > leadZ - bandSize * 60 && n < 90 {
            let z1: Double = z - bandSize
            if let a = cam.project(P3(cam.eye.x, 0, z)), let b = cam.project(P3(cam.eye.x, 0, z1)), n % 2 == 0 {
                let fogK: Double = (1 - exp(-b.depth * look.fogDensity * 0.012)).clamped(0, 0.8)
                c.rect(0, b.y, width, Swift.max(a.y - b.y, 0.5), alt.mixed(look.fog, fogK).withAlpha(0.45))
            }
            z = z1
            n += 1
        }
        // Water beyond the shore.
        var shoreZ: Double? = nil
        if setting == "beach" { shoreZ = leadZ - bandSize * 7 }
        if setting == "lake" { shoreZ = leadZ - bandSize * 6 }
        if let sz = shoreZ, let shore = cam.project(P3(cam.eye.x, 0, sz)) {
            c.rect(0, horizon, width, Swift.max(shore.y - horizon, 0), .linear(look.water.mixed(look.fog, 0.4), look.water, FP(0, horizon), FP(0, shore.y)))
            c.rect(0, shore.y - 3 * unit, width, 6 * unit, VColor.white.withAlpha(0.85))
            waves(c, cam: cam, from: horizon, to: shore.y, time: time, color: look.water.mixed(.white, 0.45))
        }
        if setting == "ocean" { waves(c, cam: cam, from: horizon, to: height, time: time, color: look.water.mixed(.white, 0.45)) }
        if setting == "road" || setting == "city" {
            let half: Double = Swift.max(bandSize * 1.6, 2.4)
            let zc: Double = leadZ - half * 0.2
            if let far = cam.project(P3(cam.eye.x, 0, zc - half)), let near = cam.project(P3(cam.eye.x, 0, zc + half)) {
                c.rect(0, far.y, width, near.y - far.y, VColor(hex: "#4A4D55"))
                c.rect(0, far.y, width, 3 * unit, VColor(hex: "#D9D9D2"))
                c.rect(0, near.y - 3 * unit, width, 3 * unit, VColor(hex: "#D9D9D2"))
                // Dashes along the centre.
                let dash: Double = half * 1.2
                if let mid = cam.project(P3(cam.eye.x, 0, zc)) {
                    let k: Double = mid.scale
                    let left: Double = cam.worldX(screenX: 0, depth: mid.depth)
                    var x: Double = (left / (dash * 2)).rounded(.down) * dash * 2
                    while true {
                        let sx: Double = width / 2 + (x - cam.eye.x) * k
                        if sx > width { break }
                        c.rect(sx, mid.y - 2 * unit, dash * k, 4 * unit, VColor(hex: "#F2D16B"))
                        x += dash * 2
                    }
                }
                if setting == "city" { pavement(c, cam: cam, near: zc + half, far: zc - half, look: look) }
            }
        }
        if setting == "volcano" {
            var rng = VideoRandom(seed &+ 21)
            for _ in 0..<8 {
                let wx: Double = cam.eye.x + rng.range(-30, 30)
                let wz: Double = leadZ - rng.range(-2, 25)
                guard let p = cam.project(P3(wx, 0, wz)) else { continue }
                let l: Double = rng.range(1, 3) * p.scale
                let glow: Double = 0.6 + 0.4 * sin(time * 2 + wx)
                c.stroke([FP(p.x - l, p.y), FP(p.x - l * 0.2, p.y + l * 0.05), FP(p.x + l, p.y - l * 0.04)], VColor(hex: "#FF7A2B").withAlpha(glow), width: Swift.max(1.5, p.scale * 0.12))
            }
        }
        if setting == "moon" || setting == "mars" {
            var rng = VideoRandom(seed &+ 22)
            for _ in 0..<10 {
                let wx: Double = cam.eye.x + rng.range(-25, 25)
                let wz: Double = leadZ - rng.range(-1, 30)
                guard let p = cam.project(P3(wx, 0, wz)) else { continue }
                let r: Double = rng.range(0.6, 2.2) * p.scale
                c.fill(FlatShapes.ellipse(p.x, p.y, r, r * 0.25), look.groundAlt.scaled(0.85))
                c.fill(FlatShapes.ellipse(p.x, p.y - r * 0.04, r * 0.8, r * 0.17), look.groundAlt.scaled(0.7))
            }
        }
    }

    /// Sidewalks in front of and behind a city road: slabs with joints and a kerb.
    private func pavement(_ c: FlatCanvas, cam: StageCamera, near zNear: Double, far zFar: Double, look: EnvironmentLook) {
        let slab: VColor = VColor(hex: "#B9B4AA").mixed(look.fog, 0.1)
        let joint: VColor = slab.scaled(0.82)
        let kerb: VColor = VColor(hex: "#8E8A83")
        // Behind the road: a strip 4 m deep.
        if let back = cam.project(P3(cam.eye.x, 0, zFar - 4)), let edge = cam.project(P3(cam.eye.x, 0, zFar)) {
            c.rect(0, back.y, width, edge.y - back.y, slab)
            c.rect(0, edge.y - 3 * unit, width, 3 * unit, kerb)
        }
        // In front: pavement down to the bottom of the frame.
        guard let edge = cam.project(P3(cam.eye.x, 0, zNear)), edge.y < height else { return }
        c.rect(0, edge.y, width, height - edge.y, slab)
        c.rect(0, edge.y, width, 4 * unit, kerb)
        var z: Double = zNear + 2
        var n: Int = 0
        while n < 12, let p = cam.project(P3(cam.eye.x, 0, z)), p.y < height {
            c.rect(0, p.y, width, Swift.max(1, 1.5 * unit), joint)
            z += 2
            n += 1
        }
        // Joints running away from the camera, every 2 m.
        let zBottom: Double = cam.eye.z - 0.6
        guard let top = cam.project(P3(cam.eye.x, 0, zNear)) else { return }
        let left: Double = cam.worldX(screenX: 0, depth: top.depth)
        let right: Double = cam.worldX(screenX: width, depth: top.depth)
        var x: Double = (left / 2).rounded(.down) * 2
        var m: Int = 0
        while x <= right && m < 40 {
            if let a = cam.project(P3(x, 0, zNear)), let b = cam.project(P3(x, 0, zBottom)) {
                c.stroke([FP(a.x, a.y), FP(b.x, b.y)], joint, width: Swift.max(1, 1.5 * unit))
            }
            x += 2
            m += 1
        }
    }

    private func waves(_ c: FlatCanvas, cam: StageCamera, from y0: Double, to y1: Double, time: Double, color: VColor) {
        guard y1 > y0 + 4 else { return }
        var y: Double = y0 + 6 * unit
        var row: Int = 0
        while y < y1 {
            let k: Double = (y - y0) / Swift.max(y1 - y0, 1)
            let len: Double = (14 + 40 * k) * unit
            let gap: Double = len * 3
            var x: Double = -((cam.scroll(depth: 40 / (k + 0.05)) * 0.2 + time * 20 * unit + Double(row) * 37).truncatingRemainder(dividingBy: gap)) - gap
            while x < width {
                c.stroke([FP(x, y), FP(x + len * 0.5, y - 2 * unit * (0.5 + k)), FP(x + len, y)], color.withAlpha(0.7), width: (1 + k * 2.5) * unit)
                x += gap
            }
            y += (6 + 26 * k) * unit
            row += 1
        }
    }

    // MARK: Props

    public struct Prop {
        public var kind: String
        public var position: P3
        public var size: Double
        public var color: VColor
        public var seed: Int

        public init(kind: String, position: P3, size: Double, color: VColor, seed: Int) {
            self.kind = kind
            self.position = position
            self.size = size
            self.color = color
            self.seed = seed
        }
    }

    private func props(cam: StageCamera, frame: VideoFrame, setting: String, seed: UInt64) -> [Prop] {
        let foliage: VColor = frame.look.foliage
        let choices: [(String, Double, VColor)]
        switch setting {
        case "forest": choices = [("tree", 5, foliage), ("bush", 0.9, foliage), ("mushroom", 0.35, VColor(hex: "#E8413B")), ("tuft", 0.25, foliage), ("rock", 0.5, VColor(hex: "#A0A4AC"))]
        case "meadow", "village", "castle", "road", "lake": choices = [("flower", 0.4, VColor(hex: "#FF8FB1")), ("flower", 0.4, VColor(hex: "#FFD84D")), ("bush", 0.8, foliage), ("tuft", 0.25, foliage), ("tree", 4.5, foliage)]
        case "mountains": choices = [("pine", 5, foliage), ("rock", 0.7, VColor(hex: "#9A9EA6")), ("tuft", 0.25, foliage)]
        case "beach": choices = [("palm", 4.5, VColor(hex: "#3E9A4A")), ("shell", 0.15, VColor(hex: "#F6C7B6")), ("rock", 0.4, VColor(hex: "#B0A69A"))]
        case "desert": choices = [("cactus", 1.8, VColor(hex: "#5E9E4A")), ("rock", 0.6, VColor(hex: "#C9945E"))]
        case "mars": choices = [("rock", 0.8, VColor(hex: "#9C4A2A")), ("rock", 0.5, VColor(hex: "#7E3A22"))]
        case "snow": choices = [("pine", 4.5, VColor(hex: "#2F5E45")), ("snowman", 1.4, .white), ("rock", 0.5, VColor(hex: "#C9D2DC"))]
        case "moon": choices = [("rock", 0.6, VColor(hex: "#8E8E92"))]
        case "volcano": choices = [("rock", 0.9, VColor(hex: "#3A3036"))]
        case "underwater": choices = [("seaweed", 1.2, VColor(hex: "#3E9A6A")), ("coral", 0.6, VColor(hex: "#FF7F6B")), ("rock", 0.6, VColor(hex: "#5E7A86")), ("seaweed", 0.9, VColor(hex: "#5BB07A"))]
        case "city": choices = [("lamp", 4, VColor(hex: "#3A3F4A")), ("tree", 3.5, foliage)]
        case "dungeon": choices = [("barrel", 0.8, VColor(hex: "#8B5A3C")), ("rock", 0.4, VColor(hex: "#6E6878"))]
        case "room": choices = [("plant", 0.9, foliage), ("ball", 0.25, VColor(hex: "#E8413B"))]
        default: choices = [("tuft", 0.25, foliage), ("bush", 0.8, foliage)]
        }
        guard !choices.isEmpty else { return [] }
        let leadHeight: Double = frame.lead.map { VideoKinds.height($0.track) } ?? 1
        let cell: Double = Swift.max(1.0, leadHeight * 2.4)
        let leadZ: Double = frame.lead?.pose.position.z ?? 0
        let refDepth: Double = cam.eye.z - leadZ
        let half: Double = width / 2 * refDepth / cam.focal + cell * 4
        let first: Int = Int(((cam.eye.x - half * 2.5) / cell).rounded(.down))
        let last: Int = Int(((cam.eye.x + half * 2.5) / cell).rounded(.up))
        guard last > first, last - first < 700 else { return [] }
        var out: [Prop] = []
        for cIndex in first...last {
            for row in 0..<3 {
                let h1: Double = VideoRandom.hash(cIndex, row * 13 + 1, seed)
                if h1 > (row == 0 ? 0.22 : (row == 1 ? 0.45 : 0.6)) { continue }
                let pick: Int = Int(VideoRandom.hash(cIndex, row * 13 + 2, seed) * Double(choices.count)) % choices.count
                let choice = choices[pick]
                if row == 0 && choice.1 > leadHeight * 1.2 { continue }
                let z: Double
                switch row {
                case 0: z = leadZ + cell * (0.8 + VideoRandom.hash(cIndex, row * 13 + 3, seed) * 0.6)
                case 1: z = leadZ - cell * (1.0 + VideoRandom.hash(cIndex, row * 13 + 3, seed) * 1.5)
                default: z = leadZ - cell * (3 + VideoRandom.hash(cIndex, row * 13 + 3, seed) * 5)
                }
                if z > cam.eye.z - 0.5 { continue }
                let x: Double = (Double(cIndex) + VideoRandom.hash(cIndex, row * 13 + 4, seed)) * cell
                out.append(Prop(kind: choice.0, position: P3(x, 0, z), size: choice.1, color: choice.2, seed: abs(cIndex) * 3 + row))
            }
        }
        return out
    }

    private func drawProp(_ c: FlatCanvas, prop: Prop, at sp: StagePoint, look: EnvironmentLook, time: Double) {
        var k: Double = prop.size * sp.scale
        if k < 3 { return }
        // A tree whose crown would leave the frame is drawn a little smaller, or left out.
        let room: Double = sp.y - height * 0.04
        if k > room {
            if room < k * 0.45 { return }
            k = room
        }
        let x: Double = sp.x
        let y: Double = sp.y
        let fogK: Double = (1 - exp(-sp.depth * look.fogDensity * 0.012)).clamped(0, 0.75)
        func col(_ v: VColor) -> VColor { v.mixed(look.fog, fogK) }
        let ink: VColor = col(FlatRenderer.ink)
        let ow: Double = Swift.max(1, k * 0.035)
        func outlined(_ pts: [FP], _ fill: VColor) {
            c.stroke(pts, ink, width: ow * 2, closed: true)
            c.fill(pts, fill)
        }
        switch prop.kind {
        case "tree":
            outlined(FlatShapes.roundedRect(x - k * 0.05, y - k * 0.5, k * 0.1, k * 0.5, k * 0.02), col(VColor(hex: "#8B5A3C")))
            outlined(FlatShapes.ellipse(x - k * 0.15, y - k * 0.58, k * 0.2, k * 0.17), col(prop.color.scaled(0.88)))
            outlined(FlatShapes.ellipse(x + k * 0.15, y - k * 0.6, k * 0.2, k * 0.17), col(prop.color.scaled(0.93)))
            outlined(FlatShapes.ellipse(x, y - k * 0.78, k * 0.24, k * 0.2), col(prop.color))
            c.fill(FlatShapes.ellipse(x - k * 0.06, y - k * 0.86, k * 0.08, k * 0.05), col(prop.color.mixed(.white, 0.3)))
        case "pine":
            c.rect(x - k * 0.04, y - k * 0.15, k * 0.08, k * 0.15, col(VColor(hex: "#6B4A33")))
            for i in 0..<3 {
                let y0: Double = y - k + Double(i) * k * 0.24
                let w: Double = k * (0.18 + Double(i) * 0.08)
                outlined([FP(x, y0), FP(x + w, y0 + k * 0.38), FP(x - w, y0 + k * 0.38)], col(prop.color.scaled(i % 2 == 0 ? 0.9 : 1)))
                if look.ground.luminance > 0.85 { c.fill([FP(x, y0), FP(x + w * 0.4, y0 + k * 0.12), FP(x - w * 0.4, y0 + k * 0.12)], col(.white)) }
            }
        case "bush":
            outlined(FlatShapes.ellipse(x - k * 0.25, y - k * 0.35, k * 0.32, k * 0.3), col(prop.color.scaled(0.9)))
            outlined(FlatShapes.ellipse(x + k * 0.22, y - k * 0.38, k * 0.3, k * 0.32), col(prop.color.scaled(0.95)))
            outlined(FlatShapes.ellipse(x, y - k * 0.5, k * 0.34, k * 0.36), col(prop.color))
            c.rect(x - k * 0.55, y - k * 0.12, k * 1.1, k * 0.12, col(prop.color.scaled(0.9)))
        case "flower":
            let sway: Double = sin(time * 1.5 + Double(prop.seed)) * k * 0.05
            c.stroke([FP(x, y), FP(x + sway, y - k * 0.7)], col(VColor(hex: "#4E9A3E")), width: Swift.max(1, k * 0.05))
            for i in 0..<5 {
                let a: Double = Double(i) / 5 * 2 * Double.pi
                c.circle(x + sway + cos(a) * k * 0.13, y - k * 0.72 + sin(a) * k * 0.13, k * 0.1, col(prop.color))
            }
            c.circle(x + sway, y - k * 0.72, k * 0.08, col(VColor(hex: "#F7D046")))
        case "tuft":
            let g: VColor = col(prop.color.scaled(0.85))
            c.fill([FP(x - k * 0.5, y), FP(x - k * 0.3, y - k), FP(x - k * 0.1, y), FP(x + k * 0.05, y - k * 1.2), FP(x + k * 0.2, y), FP(x + k * 0.4, y - k * 0.9), FP(x + k * 0.55, y)], g)
        case "rock":
            outlined(FlatShapes.ellipse(x, y - k * 0.38, k * 0.62, k * 0.42), col(prop.color))
            c.fill(FlatShapes.ellipse(x - k * 0.18, y - k * 0.55, k * 0.2, k * 0.1), col(prop.color.mixed(.white, 0.3)))
            c.rect(x - k * 0.62, y - k * 0.08, k * 1.24, k * 0.08, col(prop.color.scaled(0.85)))
        case "mushroom":
            outlined(FlatShapes.roundedRect(x - k * 0.12, y - k * 0.5, k * 0.24, k * 0.5, k * 0.08), col(VColor(hex: "#F4EBD9")))
            var cap: [FP] = []
            for i in 0...16 {
                let a: Double = Double(i) / 16 * Double.pi
                cap.append(FP(x + cos(a) * k * 0.45, y - k * 0.45 - sin(a) * k * 0.45))
            }
            outlined(cap, col(prop.color))
            c.circle(x - k * 0.15, y - k * 0.68, k * 0.07, col(.white))
            c.circle(x + k * 0.15, y - k * 0.62, k * 0.06, col(.white))
        case "palm":
            var trunk: [FP] = []
            for i in 0...8 {
                let t: Double = Double(i) / 8
                trunk.append(FP(x + sin(t * 1.2) * k * 0.15, y - t * k * 0.9))
            }
            c.fill(FlatShapes.ribbon(trunk, k * 0.08, k * 0.05), col(VColor(hex: "#9C6B45")))
            let top: FP = trunk[trunk.count - 1]
            for i in 0..<5 {
                let a: Double = -Double.pi * 0.1 - Double(i) * Double.pi * 0.2 + sin(time + Double(i)) * 0.05
                let tip = FP(top.x + cos(a) * k * 0.45, top.y - sin(a) * k * 0.45 + k * 0.12)
                c.fill(FlatShapes.ribbon([top, FP((top.x + tip.x) / 2, top.y - k * 0.08), tip], k * 0.12, k * 0.02), col(prop.color))
            }
        case "cactus":
            outlined(FlatShapes.capsule(FP(x, y), FP(x, y - k * 0.95), k * 0.12), col(prop.color))
            outlined(FlatShapes.capsule(FP(x - k * 0.25, y - k * 0.45), FP(x - k * 0.25, y - k * 0.7), k * 0.07), col(prop.color))
            outlined(FlatShapes.capsule(FP(x + k * 0.25, y - k * 0.55), FP(x + k * 0.25, y - k * 0.8), k * 0.07), col(prop.color))
            c.rect(x - k * 0.25, y - k * 0.48, k * 0.25, k * 0.08, col(prop.color))
            c.rect(x, y - k * 0.58, k * 0.25, k * 0.08, col(prop.color))
        case "snowman":
            outlined(FlatShapes.ellipse(x, y - k * 0.25, k * 0.25, k * 0.25), col(.white))
            outlined(FlatShapes.ellipse(x, y - k * 0.62, k * 0.18, k * 0.18), col(.white))
            c.circle(x + k * 0.06, y - k * 0.66, k * 0.025, ink)
            c.fill([FP(x + k * 0.1, y - k * 0.62), FP(x + k * 0.28, y - k * 0.6), FP(x + k * 0.1, y - k * 0.58)], col(VColor(hex: "#F28C28")))
        case "shell":
            c.fill(FlatShapes.ellipse(x, y - k * 0.3, k * 0.5, k * 0.35), col(prop.color))
        case "seaweed":
            var pts: [FP] = []
            for i in 0...8 {
                let t: Double = Double(i) / 8
                pts.append(FP(x + sin(t * 3 + time * 1.5 + Double(prop.seed)) * k * 0.12 * t, y - t * k))
            }
            c.fill(FlatShapes.ribbon(pts, k * 0.14, k * 0.03), col(prop.color))
        case "coral":
            for i in 0..<4 {
                let a: Double = -Double.pi / 2 + (Double(i) - 1.5) * 0.45
                c.stroke([FP(x, y), FP(x + cos(a) * k * 0.6, y + sin(a) * k * 0.9)], col(prop.color), width: k * 0.14)
            }
        case "lamp":
            c.rect(x - k * 0.02, y - k, k * 0.04, k, col(prop.color))
            c.fill(FlatShapes.roundedRect(x - k * 0.08, y - k * 1.05, k * 0.16, k * 0.1, k * 0.03), col(prop.color))
            c.fill(FlatShapes.ellipse(x, y - k * 0.97, k * 0.12, k * 0.12), .radial(VColor(hex: "#FFE9A8").withAlpha(0.8), VColor(hex: "#FFE9A8").withAlpha(0), FP(x, y - k * 0.97), k * 0.12))
        case "barrel":
            outlined(FlatShapes.roundedRect(x - k * 0.3, y - k, k * 0.6, k, k * 0.15), col(prop.color))
            c.rect(x - k * 0.3, y - k * 0.75, k * 0.6, k * 0.06, col(VColor(hex: "#5A5F6A")))
            c.rect(x - k * 0.3, y - k * 0.3, k * 0.6, k * 0.06, col(VColor(hex: "#5A5F6A")))
        case "plant":
            outlined(FlatShapes.roundedRect(x - k * 0.18, y - k * 0.32, k * 0.36, k * 0.32, k * 0.05), col(VColor(hex: "#C46A3A")))
            for i in 0..<5 {
                let a: Double = -Double.pi / 2 + (Double(i) - 2) * 0.4
                c.fill(FlatShapes.ellipse(x + cos(a) * k * 0.3, y - k * 0.32 + sin(a) * k * 0.35, k * 0.09, k * 0.22, rotation: a + Double.pi / 2), col(prop.color))
            }
        case "ball":
            outlined(FlatShapes.ellipse(x, y - k * 0.5, k * 0.5, k * 0.5), col(prop.color))
        default:
            break
        }
    }

    // MARK: Characters

    private func drawActor(_ c: FlatCanvas, actor: PosedActor, at sp: StagePoint, cam: StageCamera, look: EnvironmentLook, frame: VideoFrame) {
        let track: ActorTrack = actor.track
        let pose: ActorPose = actor.pose
        let heightM: Double = VideoKinds.height(track) * pose.growth
        let k: Double = heightM * sp.scale
        if k < 2 { return }
        let moving: Bool = pose.speed > 0.08
        let blink: Bool = VideoMotion.fract(frame.time * 0.33 + Double(track.id) * 0.17) < 0.035
        let wheelRadius: Double = Swift.max(heightM * 0.2, 0.05)
        let lookInfo = FlatCharacters.Look(color: VColor(hex: track.color), accent: VColor(hex: track.accent), phase: pose.phase,
                                           flap: pose.flap, moving: moving, action: track.action(at: frame.local), time: frame.time,
                                           id: track.id, roll: pose.travelled / wheelRadius, blink: blink)
        let parts: [FlatPart] = FlatCharacters.parts(kind: track.kind, look: lookInfo)
        var facing: Double = pose.facingRight ? 1 : -1
        if pose.spin != 0 && track.kind != "planet" { facing *= cos(pose.spin) >= 0 ? 1 : -1 }
        let squash: Double = pose.squash
        let sx: Double = 1 / squash.squareRoot()
        let lean: Double = pose.lean * 0.6
        let cl: Double = cos(lean)
        let sl: Double = sin(lean)
        let bob: Double = pose.bob / Swift.max(heightM, 0.01)
        let bx: Double = sp.x
        let by: Double = sp.y
        let fogK: Double = (1 - exp(-sp.depth * look.fogDensity * 0.012)).clamped(0, 0.6)
        let night: Bool = frame.shot.timeOfDay == "night"
        func transform(_ p: FP) -> FP {
            let x: Double = p.x * sx
            let y: Double = p.y * squash + bob
            let rx: Double = x * cl + y * sl
            let ry: Double = -x * sl + y * cl
            return FP(bx + rx * k * facing, by - ry * k)
        }
        func tone(_ v: VColor) -> VColor {
            var out: VColor = v.mixed(look.fog, fogK)
            if night { out = out.mixed(VColor(hex: "#2A3560"), 0.18) }
            return out
        }
        // Shadow.
        if !look.space && frame.shot.setting != "sky" && !look.underwater || look.underwater && pose.position.y < 1.5 {
            let air: Double = pose.position.y + pose.bob
            let shadowK: Double = (1 - air / Swift.max(heightM * 3, 0.5)).clamped(0, 1)
            if shadowK > 0.05, let g = cam.project(P3(pose.position.x, 0, pose.position.z)) {
                let info: VideoKinds.Info = VideoKinds.info(track.kind)
                let half: Double = Swift.max(info.length / Swift.max(info.height, 0.01), 0.6) * 0.42 * k * (0.6 + 0.4 * shadowK)
                c.fill(FlatShapes.ellipse(g.x, g.y, half, half * 0.18), VColor(0, 0, 0, 0.22 * shadowK))
            }
        }
        let ow: Double = (k * 0.032).clamped(1.1 * unit, 6 * unit)
        let ink: VColor = tone(FlatRenderer.ink)
        for layer in 0...3 {
            let layerParts: [FlatPart] = parts.filter { $0.layer == layer }
            if layerParts.isEmpty { continue }
            var screen: [[FP]] = []
            for part in layerParts { screen.append(part.points.map(transform)) }
            for (i, part) in layerParts.enumerated() {
                if case .body = part.kind { c.stroke(screen[i], ink, width: ow * 2, closed: true) }
            }
            for (i, part) in layerParts.enumerated() {
                switch part.kind {
                case .body, .plain: c.fill(screen[i], tone(part.color))
                default: break
                }
            }
            for (i, part) in layerParts.enumerated() {
                switch part.kind {
                case .detail: c.fill(screen[i], tone(part.color))
                case .line(let w): c.stroke(screen[i], tone(part.color), width: Swift.max(w * k, 0.8 * unit))
                default: break
                }
            }
        }
    }

    // MARK: Effects

    private func particles(_ c: FlatCanvas, cam: StageCamera, frame: VideoFrame) {
        let list: [VideoParticle] = VideoParticles.particles(frame, seed: plan.seed &+ UInt64(frame.shotIndex) &* 101)
        for p in list {
            var x: Double
            var y: Double
            var size: Double
            var tail: (Double, Double)
            if p.screen {
                x = p.position.x * width
                y = p.position.y * height
                size = Swift.max(p.size * height, 1)
                tail = (p.tail.x * height, -p.tail.y * height)
            } else {
                guard let sp = cam.project(p.position) else { continue }
                x = sp.x
                y = sp.y
                size = p.size * sp.scale
                tail = (p.tail.x * sp.scale, -p.tail.y * sp.scale)
            }
            let col: VColor = p.color.withAlpha(p.color.a * p.alpha.clamped(0, 1))
            if col.a < 0.01 { continue }
            switch p.shape {
            case .dot, .flake:
                c.circle(x, y, Swift.max(size * 0.5, 0.8 * unit), col)
            case .spark:
                c.stroke([FP(x, y), FP(x + tail.0, y + tail.1)], col, width: Swift.max(size, 1.2 * unit))
                c.circle(x, y, Swift.max(size * 0.8, 1.2 * unit), col.mixed(.white, 0.4))
            case .streak:
                c.stroke([FP(x, y), FP(x + tail.0, y + tail.1)], col, width: Swift.max(size, 1.2 * unit))
            case .rect:
                let s: Double = Swift.max(size, 2 * unit)
                c.fill(FlatShapes.roundedRect(x - s / 2, y - s * 0.3, s, s * 0.6, 0).map { rotate($0, around: FP(x, y), by: p.rotation) }, col)
            case .star:
                let s: Double = Swift.max(size, 2 * unit)
                c.fill(FlatShapes.star(x, y, s, s * 0.32, points: 4, rotation: p.rotation), col)
                c.circle(x, y, s * 0.25, VColor.white.withAlpha(col.a))
            case .heart:
                let s: Double = Swift.max(size, 3 * unit)
                c.stroke(FlatShapes.heart(x, y, s * 0.55), FlatRenderer.ink.withAlpha(col.a), width: Swift.max(1.5 * unit, s * 0.1), closed: true)
                c.fill(FlatShapes.heart(x, y, s * 0.55), col)
                c.circle(x - s * 0.18, y - s * 0.15, s * 0.09, VColor.white.withAlpha(col.a * 0.8))
            case .puff:
                c.circle(x, y, Swift.max(size * 0.5, 2 * unit), col)
                c.circle(x - size * 0.12, y - size * 0.14, Swift.max(size * 0.3, 1 * unit), col.mixed(.white, 0.3))
            case .flame:
                c.fill(teardrop(x, y, Swift.max(size * 0.5, 2 * unit)).map { FP($0.x, 2 * y - $0.y) }, col)
                c.circle(x, y - size * 0.05, Swift.max(size * 0.22, 1 * unit), VColor(hex: "#FFF8D8").withAlpha(col.a))
            case .glow:
                let r: Double = Swift.max(size, 2 * unit)
                c.fill(FlatShapes.ellipse(x, y, r, r), .radial(col, col.withAlpha(0), FP(x, y), r))
            case .bubble:
                let r: Double = Swift.max(size * 0.5, 2 * unit)
                c.stroke(FlatShapes.ellipse(x, y, r, r), VColor.white.withAlpha(col.a * 0.9), width: Swift.max(1, r * 0.18), closed: true)
                c.circle(x - r * 0.35, y - r * 0.35, r * 0.22, VColor.white.withAlpha(col.a))
            case .leaf, .petal:
                let s: Double = Swift.max(size, 2 * unit)
                c.fill(FlatShapes.ellipse(x, y, s, s * 0.45, rotation: p.rotation), col)
            case .glyph:
                glyph(c, p.glyph, x: x, y: y, size: Swift.max(size, 10 * unit), color: col)
            case .bolt:
                var pts: [FP] = []
                for q in p.points { if let sp = cam.project(q) { pts.append(FP(sp.x, sp.y)) } }
                c.stroke(pts, col.withAlpha(col.a * 0.35), width: 10 * unit)
                c.stroke(pts, col, width: 3 * unit)
            case .note:
                glyph(c, "♪", x: x, y: y, size: Swift.max(size, 10 * unit), color: col)
            }
        }
    }

    private func rotate(_ p: FP, around o: FP, by a: Double) -> FP {
        let dx: Double = p.x - o.x
        let dy: Double = p.y - o.y
        return FP(o.x + dx * cos(a) - dy * sin(a), o.y + dx * sin(a) + dy * cos(a))
    }

    /// Speech symbols in a little bubble ("!", "?", "Z").
    private func glyph(_ c: FlatCanvas, _ g: String, x: Double, y: Double, size: Double, color: VColor) {
        let s: Double = size
        let ink: VColor = FlatRenderer.ink.withAlpha(color.a)
        let w: Double = Swift.max(s * 0.14, 2 * unit)
        switch g {
        case "!":
            c.stroke(FlatShapes.ellipse(x, y - s * 0.5, s * 0.42, s * 0.52), ink, width: w, closed: true)
            c.fill(FlatShapes.ellipse(x, y - s * 0.5, s * 0.42, s * 0.52), VColor.white.withAlpha(color.a))
            c.stroke([FP(x, y - s * 0.82), FP(x, y - s * 0.38)], color, width: s * 0.16)
            c.circle(x, y - s * 0.2, s * 0.09, color)
        case "?":
            c.stroke(FlatShapes.ellipse(x, y - s * 0.5, s * 0.42, s * 0.52), ink, width: w, closed: true)
            c.fill(FlatShapes.ellipse(x, y - s * 0.5, s * 0.42, s * 0.52), VColor.white.withAlpha(color.a))
            var hook: [FP] = []
            for i in 0...10 {
                let a: Double = Double.pi * 1.1 - Double(i) / 10 * Double.pi * 1.35
                hook.append(FP(x + cos(a) * s * 0.15, y - s * 0.7 - sin(a) * s * 0.13))
            }
            hook.append(FP(x, y - s * 0.4))
            c.stroke(hook, color, width: s * 0.12)
            c.circle(x, y - s * 0.22, s * 0.08, color)
        case "Z":
            let pts: [FP] = [FP(x - s * 0.25, y - s * 0.6), FP(x + s * 0.25, y - s * 0.6), FP(x - s * 0.25, y - s * 0.1), FP(x + s * 0.25, y - s * 0.1)]
            c.stroke(pts, ink, width: s * 0.22)
            c.stroke(pts, color, width: s * 0.12)
        default:
            c.circle(x - s * 0.1, y - s * 0.15, s * 0.12, color)
            c.stroke([FP(x + s * 0.02, y - s * 0.15), FP(x + s * 0.02, y - s * 0.7), FP(x + s * 0.25, y - s * 0.6)], color, width: s * 0.08)
        }
    }

    // MARK: Light, weather and transitions

    private func grade(_ c: FlatCanvas, frame: VideoFrame, night: Bool) {
        let look: EnvironmentLook = frame.look
        if night && !look.space { c.rect(0, 0, width, height, VColor(hex: "#0E1636").withAlpha(0.28)) }
        if frame.shot.timeOfDay == "sunset" { c.rect(0, 0, width, height, .linear(VColor(hex: "#FF9A4A").withAlpha(0.16), VColor(hex: "#FF6A4A").withAlpha(0.04), FP(0, 0), FP(0, height))) }
        if look.underwater { c.rect(0, 0, width, height, VColor(hex: "#0E5A80").withAlpha(0.14)) }
        if frame.shot.weather == "rain" || frame.shot.weather == "storm" { c.rect(0, 0, width, height, VColor(hex: "#3A4250").withAlpha(0.2)) }
        if frame.shot.weather == "fog" { c.rect(0, 0, width, height, .linear(look.fog.withAlpha(0.15), look.fog.withAlpha(0.45), FP(0, 0), FP(0, height * 0.7))) }
        // Soft vignette.
        c.fill(contours: [FlatShapes.roundedRect(-2, -2, width + 4, height + 4, 0), FlatShapes.ellipse(width / 2, height / 2, width * 0.62, height * 0.68)],
               .solid(VColor(0, 0, 0, 0.06)))
        let flash: Double = Swift.max(frame.lightningFlash * 0.55, frame.hitFlash * 0.5)
        if flash > 0 { c.rect(0, 0, width, height, VColor.white.withAlpha(flash)) }
        if frame.shot.transitionIn == .iris && frame.local < 0.7 {
            let u: Double = Ease.easeInOut.apply((frame.local / 0.7).clamped(0, 1))
            let maxR: Double = (width * width + height * height).squareRoot() / 2
            let r: Double = Swift.max(u * maxR, 0.5)
            c.fill(contours: [FlatShapes.roundedRect(-2, -2, width + 4, height + 4, 0), FlatShapes.ellipse(width / 2, height / 2, r, r, segments: 64)],
                   .solid(VColor(hex: "#08080C")))
        }
        if frame.fade > 0 { c.rect(0, 0, width, height, (frame.fadeWhite ? VColor.white : VColor.black).withAlpha(frame.fade)) }
    }
}
