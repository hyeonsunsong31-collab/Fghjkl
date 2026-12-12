import Foundation

/// Renders the pixel-art style: a low-resolution frame (about 320×180) with dithered skies,
/// parallax backdrops, a perspective tile floor, original sprites and pixel effects.
/// The app enlarges it with nearest-neighbour scaling, so every pixel stays crisp.
public final class PixelRenderer {
    /// Rolling dunes: a slow swell plus noise (typed steps: Swift Playground's type-checker
    /// memory limit).
    private static func dunes(_ x: Double, seed: UInt64) -> Double {
        let swell: Double = 10 * (0.5 + 0.5 * sin(x / 37 + 1.3))
        let noise: Double = 6 * VideoNoise.value(x / 60, 0.2, seed: seed)
        return swell + noise
    }

    public let plan: VideoPlan
    /// Enlargement to the video size.
    public let scale: Int
    public let width: Int
    public let height: Int
    private var spriteCache: [String: PixelImage] = [:]
    private var tileCache: [String: PixelImage] = [:]
    private var spriteHeights: [String: Int] = [:]

    public init(plan: VideoPlan) {
        self.plan = plan
        let short: Int = Swift.min(plan.width, plan.height)
        let s: Int = Swift.max(1, Int((Double(short) / 180).rounded()))
        scale = s
        width = (plan.width + s - 1) / s
        height = (plan.height + s - 1) / s
    }

    /// The frame at video time `t` (low resolution; enlarge by `scale`).
    public func render(at t: Double) -> PixelImage {
        let frame = VideoFrame.make(plan, at: t)
        return render(frame)
    }

    public func render(_ frame: VideoFrame) -> PixelImage {
        var img = PixelImage(width: width, height: height, fill: frame.look.skyTop)
        // A low camera keeps the horizon near the middle, like a side-scrolling game.
        let cam: StageCamera = frame.flatCamera(width: Double(width), height: Double(height), maxPitch: 7, minLead: 0.1)
        let look: EnvironmentLook = frame.look
        let setting: String = frame.shot.setting
        let night: Bool = frame.shot.timeOfDay == "night"
        let seed: UInt64 = frame.shot.sceneSeed

        drawSky(&img, cam: cam, look: look, setting: setting, time: frame.time, seed: seed)
        let planetInCast: Bool = frame.actors.contains { $0.track.kind == "planet" }
        drawBackdrop(&img, cam: cam, look: look, setting: setting, night: night, time: frame.time, seed: seed, planet: !planetInCast)
        drawGround(&img, cam: cam, look: look, setting: setting, time: frame.time, seed: seed, frame: frame)

        // Props and actors back to front.
        var items: [(depth: Double, draw: (inout PixelImage) -> Void)] = []
        for prop in props(cam: cam, frame: frame, setting: setting, seed: seed) {
            guard let sp = cam.project(prop.position) else { continue }
            let drawProp: (inout PixelImage) -> Void = { [unowned self] canvas in
                self.drawProp(&canvas, prop: prop, at: sp, look: look, night: night)
            }
            items.append((sp.depth, drawProp))
        }
        for actor in frame.actors {
            guard let sp = cam.project(actor.pose.position) else { continue }
            let drawActor: (inout PixelImage) -> Void = { [unowned self] canvas in
                self.drawActor(&canvas, actor: actor, at: sp, cam: cam, look: look, night: night, frame: frame)
            }
            items.append((sp.depth, drawActor))
        }
        items.sort { $0.depth > $1.depth }
        for item in items { item.draw(&img) }

        drawParticles(&img, cam: cam, frame: frame)
        grade(&img, frame: frame, night: night)
        return img
    }

    // MARK: Sky

    private func drawSky(_ img: inout PixelImage, cam: StageCamera, look: EnvironmentLook, setting: String, time: Double, seed: UInt64) {
        let horizon: Double = cam.horizonY
        let w: Int = width
        let h: Int = height
        let indoor: Bool = setting == "room" || setting == "dungeon"
        let steps: Int = 7
        for y in 0..<h {
            // Gradient from the top of the frame to the horizon (the sky continues below it where nothing covers it).
            let span: Double = Swift.max(horizon, Double(h) * 0.35)
            let tt: Double = (Double(y) / span).clamped(0, 1)
            for x in 0..<w {
                let c: VColor = Dither.band(look.skyTop, look.skyHorizon, indoor ? 0.5 : tt, steps: steps, x: x, y: y)
                img.plot(x, y, c.bytes)
            }
        }
        if indoor { return }
        // Stars.
        if look.stars > 0.05 {
            var rng = VideoRandom(seed &+ 404)
            let n: Int = Int(Double(w * h) / 160 * look.stars)
            for _ in 0..<n {
                let x: Int = rng.int(w)
                let y: Int = rng.int(Swift.max(Int(horizon), 1))
                let tw: Double = 0.55 + 0.45 * sin(time * rng.range(1.5, 4) + rng.unit() * 6)
                let big: Bool = rng.chance(0.06)
                let c: VColor = VColor(1, 1, rng.range(0.8, 1), tw)
                img.plot(x, y, c.bytes)
                if big {
                    img.plot(x - 1, y, c.withAlpha(tw * 0.4).bytes)
                    img.plot(x + 1, y, c.withAlpha(tw * 0.4).bytes)
                    img.plot(x, y - 1, c.withAlpha(tw * 0.4).bytes)
                    img.plot(x, y + 1, c.withAlpha(tw * 0.4).bytes)
                }
            }
        }
        // Sun or moon, fixed in the sky (very far away).
        let elevation: Double = look.sunElevation
        if look.underwater {
            // Light shafts from the surface.
            for k in 0..<5 {
                let x0: Double = Double(w) * (Double(k) * 0.23 + 0.05) + sin(time * 0.4 + Double(k)) * 6 - cam.scroll(depth: 60).truncatingRemainder(dividingBy: Double(w))
                let shaft: VColor = VColor(hex: "#BDEBFF").withAlpha(0.10)
                var pts: [(Double, Double)] = []
                pts.append((x0, 0))
                pts.append((x0 + 10, 0))
                pts.append((x0 + 34, Double(h)))
                pts.append((x0 + 18, Double(h)))
                img.fillPolygon(pts, shaft)
            }
            return
        }
        let sx: Double = Double(w) * (0.72 - look.sunAzimuth / 400)
        let sy: Double = horizon - (elevation / 90) * horizon * 0.95
        if look.showMoon || setting == "space" || setting == "moon" {
            let mx: Double = Double(w) * 0.78
            let my: Double = Swift.max(horizon * 0.28, 12)
            if setting == "moon" {
                drawPlanetDisc(&img, cx: mx, cy: my, r: Double(h) * 0.09, base: VColor(hex: "#3D7FD8"), band: VColor(hex: "#4CA35A"), seed: 3, ring: false)
            } else {
                img.fillDisc(mx, my, Double(h) * 0.06 + 2, VColor(hex: "#FFF6D8").withAlpha(0.18))
                img.fillDisc(mx, my, Double(h) * 0.06, VColor(hex: "#F4F1DE"))
                img.fillDisc(mx - 2, my - 1, Double(h) * 0.015, VColor(hex: "#D8D3BC"))
                img.fillDisc(mx + 2, my + 2, Double(h) * 0.01, VColor(hex: "#D8D3BC"))
            }
        } else if look.sunIntensity > 0.3 && elevation > -4 && sy < horizon + 4 {
            let r: Double = Double(h) * (elevation < 12 ? 0.075 : 0.055)
            let sun: VColor = look.sunColor
            img.fillDisc(sx, sy, r + 4, sun.withAlpha(0.12))
            img.fillDisc(sx, sy, r + 2, sun.withAlpha(0.25))
            img.fillDisc(sx, sy, r, sun.mixed(.white, 0.4))
        }
        // Clouds drifting slowly.
        if look.clouds > 0.05 {
            var rng = VideoRandom(seed &+ 77)
            let n: Int = Int(2 + look.clouds * 6)
            let cloudColor: VColor = look.skyHorizon.mixed(.white, 0.65)
            let shade: VColor = cloudColor.mixed(look.skyTop, 0.25)
            for _ in 0..<n {
                let depth: Double = rng.range(260, 600)
                let baseX: Double = rng.range(0, Double(w) * 1.6)
                let x: Double = (baseX - cam.scroll(depth: depth) + time * 2.0).truncatingRemainder(dividingBy: Double(w) * 1.6)
                let cx: Double = x < -30 ? x + Double(w) * 1.6 : x
                let cy: Double = rng.range(Double(h) * 0.08, Swift.max(horizon * 0.7, Double(h) * 0.12))
                let size: Double = rng.range(5, 11)
                drawCloud(&img, cx: cx, cy: cy, size: size, color: cloudColor, shade: shade, seed: rng.next())
            }
        }
    }

    private func drawCloud(_ img: inout PixelImage, cx: Double, cy: Double, size: Double, color: VColor, shade: VColor, seed: UInt64) {
        var rng = VideoRandom(seed)
        let puffs: Int = 4
        for k in 0..<puffs {
            let ox: Double = (Double(k) - 1.5) * size * 0.9
            let r: Double = size * (k == 1 || k == 2 ? 1.0 : 0.7) * rng.range(0.85, 1.1)
            img.fillDisc(cx + ox, cy + size * 0.3, r, shade)
            img.fillDisc(cx + ox, cy, r, color)
        }
        img.fillRect(Int(cx - size * 2), Int(cy + size * 0.3), Int(size * 4), Int(size * 0.6), shade)
    }

    // MARK: Backdrops

    private func drawBackdrop(_ img: inout PixelImage, cam: StageCamera, look: EnvironmentLook, setting: String, night: Bool, time: Double, seed: UInt64, planet: Bool) {
        let horizon: Double = cam.horizonY
        let farColor: VColor = look.distant.mixed(look.skyHorizon, 0.35)
        switch setting {
        case "room":
            drawRoomWall(&img, cam: cam, look: look, night: night, seed: seed)
            return
        case "dungeon":
            drawDungeonWall(&img, cam: cam, look: look, time: time, seed: seed)
            return
        case "space":
            drawNebula(&img, seed: seed)
            if planet {
                let px: Double = Double(width) * 0.28 - cam.scroll(depth: 4000)
                drawPlanetDisc(&img, cx: px, cy: Double(height) * 0.62, r: Double(height) * 0.3, base: VColor(hex: "#C46A3A"),
                               band: VColor(hex: "#E8B07A"), seed: seed, ring: true)
            }
            return
        case "sky":
            silhouette(&img, cam: cam, depth: 300, baseY: -40, color: look.ground.mixed(look.skyHorizon, 0.2), seed: seed &+ 5) { (x: Double) -> Double in
                6 * VideoNoise.fractal(x / 40, 0, octaves: 3, seed: seed) + 2
            }
            return
        case "underwater":
            silhouette(&img, cam: cam, depth: 90, baseY: 0, color: look.distant, seed: seed) { (x: Double) -> Double in
                8 * VideoNoise.ridged(x / 30, 0.5, octaves: 3, seed: seed)
            }
            return
        default:
            break
        }
        // Far range.
        let tall: Bool = setting == "mountains" || setting == "snow"
        let farAmp: Double = tall ? 170 : (setting == "desert" || setting == "beach" || setting == "ocean" ? 40 : 90)
        if setting != "ocean" && setting != "beach" {
            silhouette(&img, cam: cam, depth: 650, baseY: 0, color: farColor, seed: seed &+ 1) { (x: Double) -> Double in
                farAmp * (0.25 + 0.75 * VideoNoise.ridged(x / 260, 1.5, octaves: 4, seed: seed &+ 1))
            }
            if tall {
                // Snow caps.
                let cap: VColor = VColor(hex: "#F4F7FB").mixed(look.skyHorizon, 0.3)
                capTops(&img, cam: cam, depth: 650, seed: seed &+ 1, amp: farAmp, color: cap)
            }
        } else {
            // A far island now and then.
            silhouette(&img, cam: cam, depth: 1400, baseY: 0, color: farColor, seed: seed &+ 2) { (x: Double) -> Double in
                let n: Double = VideoNoise.value(x / 500, 3.3, seed: seed &+ 2)
                return n > 0.62 ? (n - 0.62) * 260 : 0
            }
        }
        if setting == "volcano" {
            let cx: Double = Double(width) * 0.62 - cam.scroll(depth: 700) * 0.02
            var pts: [(Double, Double)] = []
            pts.append((cx - Double(width) * 0.45, horizon + 1))
            pts.append((cx - Double(width) * 0.07, horizon - Double(height) * 0.38))
            pts.append((cx + Double(width) * 0.07, horizon - Double(height) * 0.38))
            pts.append((cx + Double(width) * 0.45, horizon + 1))
            img.fillPolygon(pts, look.distant)
            let glow: Double = 0.6 + 0.4 * sin(time * 3)
            img.fillDisc(cx, horizon - Double(height) * 0.38, Double(width) * 0.06, VColor(hex: "#FF6A2B").withAlpha(0.35 * glow))
            img.fillRect(Int(cx - Double(width) * 0.06), Int(horizon - Double(height) * 0.385), Int(Double(width) * 0.12), 2, VColor(hex: "#FFB347"))
            for k in 0..<4 {
                let a: Double = VideoMotion.fract(time * 0.12 + Double(k) * 0.25)
                img.fillDisc(cx + a * 18, horizon - Double(height) * 0.42 - a * 30, 4 + a * 9, VColor(hex: "#5A4A4E").withAlpha(0.6 * (1 - a)))
            }
        }
        // Middle distance.
        let midColor: VColor = look.foliage.mixed(look.fog, 0.45).scaled(0.95)
        switch setting {
        case "city":
            drawSkyline(&img, cam: cam, depth: 160, look: look, night: night, seed: seed)
        case "desert", "mars":
            silhouette(&img, cam: cam, depth: 180, baseY: 0, color: look.groundAlt.mixed(look.fog, 0.35), seed: seed &+ 3) { (x: Double) -> Double in
                Self.dunes(x, seed: seed)
            }
        case "ocean", "beach", "sky", "moon":
            break
        case "volcano":
            silhouette(&img, cam: cam, depth: 160, baseY: 0, color: look.groundAlt.scaled(0.8), seed: seed &+ 3) { (x: Double) -> Double in
                14 * VideoNoise.ridged(x / 50, 2.5, octaves: 3, seed: seed)
            }
        default:
            silhouette(&img, cam: cam, depth: 220, baseY: 0, color: midColor, seed: seed &+ 3) { (x: Double) -> Double in
                (tall ? 34 : 16) * (0.3 + 0.7 * VideoNoise.fractal(x / 90, 4.5, octaves: 3, seed: seed &+ 3))
            }
        }
        // Near backdrop: tree lines, houses, castles.
        switch setting {
        case "forest", "snow", "lake", "mountains":
            treeLine(&img, cam: cam, depth: 70, look: look, snowy: setting == "snow", pines: setting != "lake", seed: seed)
        case "village", "meadow", "road":
            treeLine(&img, cam: cam, depth: 90, look: look, snowy: false, pines: false, seed: seed)
        case "castle":
            treeLine(&img, cam: cam, depth: 120, look: look, snowy: false, pines: false, seed: seed)
            drawCastle(&img, cam: cam, position: P3(cam.eye.x * 0.6, 0, -60), look: look, night: night)
        default:
            break
        }
    }

    /// Fills each column from the horizon up to a world height profile at a fixed depth.
    private func silhouette(_ img: inout PixelImage, cam: StageCamera, depth: Double, baseY: Double, color: VColor, seed: UInt64,
                            profile: (Double) -> Double) {
        let b = color.bytes
        let z: Double = cam.eye.z - depth
        for x in 0..<width {
            let wx: Double = cam.worldX(screenX: Double(x) + 0.5, depth: depth)
            let top: Double = baseY + profile(wx)
            guard let pTop = cam.project(P3(wx, top, z)), let pBase = cam.project(P3(wx, baseY - 40, z)) else { continue }
            let y0: Int = Swift.max(0, Int(pTop.y.rounded()))
            let y1: Int = Swift.min(height - 1, Int(pBase.y.rounded()))
            if y1 < y0 { continue }
            for y in y0...y1 { img.plot(x, y, b) }
        }
    }

    private func capTops(_ img: inout PixelImage, cam: StageCamera, depth: Double, seed: UInt64, amp: Double, color: VColor) {
        let z: Double = cam.eye.z - depth
        for x in 0..<width {
            let wx: Double = cam.worldX(screenX: Double(x) + 0.5, depth: depth)
            let n: Double = VideoNoise.ridged(wx / 260, 1.5, octaves: 4, seed: seed)
            let top: Double = amp * (0.25 + 0.75 * n)
            if top < amp * 0.62 { continue }
            let capDepth: Double = (top - amp * 0.62) * 0.6
            guard let a = cam.project(P3(wx, top, z)), let b = cam.project(P3(wx, top - capDepth, z)) else { continue }
            let y0: Int = Int(a.y.rounded())
            let y1: Int = Int(b.y.rounded()) + (x % 3 == 0 ? 1 : 0)
            if y1 < y0 { continue }
            for y in y0...y1 { img.plot(x, y, color.bytes) }
        }
    }

    private func treeLine(_ img: inout PixelImage, cam: StageCamera, depth: Double, look: EnvironmentLook, snowy: Bool, pines: Bool, seed: UInt64) {
        let z: Double = cam.eye.z - depth
        let spacing: Double = 4.5
        let left: Double = cam.worldX(screenX: -20, depth: depth)
        let right: Double = cam.worldX(screenX: Double(width) + 20, depth: depth)
        var cell: Int = Int((left / spacing).rounded(.down))
        let last: Int = Int((right / spacing).rounded(.up))
        let dark: VColor = look.foliage.mixed(look.fog, 0.3).scaled(0.85)
        let light: VColor = dark.mixed(VColor(hex: "#DDEE99"), 0.15)
        while cell <= last {
            let r: Double = VideoRandom.hash(cell, 7, seed)
            let x: Double = (Double(cell) + r * 0.6) * spacing
            let treeH: Double = 7 + VideoRandom.hash(cell, 9, seed) * 6
            if let base = cam.project(P3(x, 0, z)), let top = cam.project(P3(x, treeH, z)) {
                let hpx: Double = base.y - top.y
                let half: Double = Swift.max(hpx * (pines ? 0.28 : 0.38), 1.5)
                if pines {
                    var pts: [(Double, Double)] = []
                    pts.append((base.x - half, base.y - hpx * 0.15))
                    pts.append((base.x, top.y))
                    pts.append((base.x + half, base.y - hpx * 0.15))
                    img.fillPolygon(pts, dark)
                    if snowy {
                        var cap: [(Double, Double)] = []
                        cap.append((base.x - half * 0.35, top.y + hpx * 0.3))
                        cap.append((base.x, top.y))
                        cap.append((base.x + half * 0.35, top.y + hpx * 0.3))
                        img.fillPolygon(cap, VColor(hex: "#F4F7FB"))
                    }
                    img.fillRect(Int(base.x - 0.5), Int(base.y - hpx * 0.16), Swift.max(1, Int(hpx * 0.08)), Int(hpx * 0.16) + 1, look.groundAlt.scaled(0.5))
                } else {
                    img.fillRect(Int(base.x - 0.5), Int(base.y - hpx * 0.4), Swift.max(1, Int(hpx * 0.1)), Int(hpx * 0.4) + 1, VColor(hex: "#5E3B26").mixed(look.fog, 0.3))
                    img.fillDisc(base.x, top.y + half, half, dark)
                    img.fillDisc(base.x - half * 0.3, top.y + half * 0.7, half * 0.45, light)
                }
            }
            cell += 1
        }
    }

    private func drawSkyline(_ img: inout PixelImage, cam: StageCamera, depth: Double, look: EnvironmentLook, night: Bool, seed: UInt64) {
        let z: Double = cam.eye.z - depth
        let spacing: Double = 14
        let left: Double = cam.worldX(screenX: -30, depth: depth)
        let right: Double = cam.worldX(screenX: Double(width) + 30, depth: depth)
        var cell: Int = Int((left / spacing).rounded(.down))
        let last: Int = Int((right / spacing).rounded(.up))
        let body: VColor = look.distant.mixed(look.skyHorizon, night ? 0.05 : 0.25).scaled(night ? 0.55 : 0.85)
        while cell <= last {
            let w: Double = spacing * (0.6 + VideoRandom.hash(cell, 1, seed) * 0.35)
            let hgt: Double = 18 + VideoRandom.hash(cell, 2, seed) * 55
            let x: Double = Double(cell) * spacing
            if let a = cam.project(P3(x, hgt, z)), let b = cam.project(P3(x + w, 0, z)) {
                let x0: Int = Int(a.x.rounded())
                let y0: Int = Int(a.y.rounded())
                let ww: Int = Swift.max(Int(b.x.rounded()) - x0, 2)
                let hh: Int = Swift.max(Int(b.y.rounded()) - y0, 2)
                img.fillRect(x0, y0, ww, hh, body.scaled(0.9 + VideoRandom.hash(cell, 3, seed) * 0.2))
                // Windows.
                var wy: Int = y0 + 2
                while wy < y0 + hh - 2 {
                    var wx: Int = x0 + 1
                    while wx < x0 + ww - 1 {
                        let lit: Bool = VideoRandom.hash(wx * 7 + cell, wy, seed) < (night ? 0.45 : 0.0)
                        let c: VColor = lit ? VColor(hex: "#FFD978") : body.mixed(look.skyHorizon, 0.35)
                        if lit || (wx + wy) % 2 == 0 { img.plot(wx, wy, c.bytes) }
                        wx += 2
                    }
                    wy += 3
                }
            }
            cell += 1
        }
    }

    private func drawCastle(_ img: inout PixelImage, cam: StageCamera, position: P3, look: EnvironmentLook, night: Bool) {
        guard let base = cam.project(position) else { return }
        let k: Double = base.scale
        let stone: VColor = VColor(hex: "#A7A4A0").mixed(look.fog, 0.25).scaled(night ? 0.6 : 1)
        let dark: VColor = stone.scaled(0.75)
        let roof: VColor = VColor(hex: "#3E5BA9").mixed(look.fog, 0.2)
        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: VColor) {
            img.fillRect(Int((base.x + x * k).rounded()), Int((base.y - (y + h) * k).rounded()), Swift.max(1, Int((w * k).rounded())), Swift.max(1, Int((h * k).rounded())), c)
        }
        rect(-12, 0, 24, 9, stone)
        for i in 0..<6 { rect(-12 + Double(i) * 4.4, 9, 2.2, 1.6, stone) }
        for tx in [-14.0, 10.0] {
            rect(tx, 0, 4, 15, dark)
            var pts: [(Double, Double)] = []
            pts.append((base.x + (tx - 0.6) * k, base.y - 15 * k))
            pts.append((base.x + (tx + 2) * k, base.y - 21 * k))
            pts.append((base.x + (tx + 4.6) * k, base.y - 15 * k))
            img.fillPolygon(pts, roof)
        }
        rect(-3, 0, 6, 18, stone)
        var keep: [(Double, Double)] = []
        keep.append((base.x - 3.8 * k, base.y - 18 * k))
        keep.append((base.x, base.y - 25 * k))
        keep.append((base.x + 3.8 * k, base.y - 18 * k))
        img.fillPolygon(keep, roof)
        rect(-1.5, 0, 3, 4.5, VColor(hex: "#3B2A20"))
        let window: VColor = night ? VColor(hex: "#FFD36B") : VColor(hex: "#2B2833")
        rect(-1, 12, 2, 2, window)
        rect(-12.8, 10, 1.2, 1.6, window)
        rect(11.4, 10, 1.2, 1.6, window)
    }

    private func drawRoomWall(_ img: inout PixelImage, cam: StageCamera, look: EnvironmentLook, night: Bool, seed: UInt64) {
        let wallTop: VColor = look.skyTop
        let stripe: VColor = look.skyTop.mixed(look.distant, 0.35)
        let floorLine: Int = Int(cam.horizonY.rounded())
        for y in 0..<Swift.max(Swift.min(floorLine, height), 0) {
            for x in 0..<width {
                let sx: Int = x + Int(cam.scroll(depth: 6).rounded())
                let c: VColor = (sx / 6) % 2 == 0 ? wallTop : stripe
                img.plot(x, y, c.bytes)
            }
        }
        // Skirting board and a window.
        img.fillRect(0, floorLine - 3, width, 3, VColor(hex: "#8B5A3C"))
        let wx: Int = Int(Double(width) * 0.55 - cam.scroll(depth: 6).truncatingRemainder(dividingBy: Double(width) * 1.5))
        let wy: Int = Swift.max(4, floorLine / 5)
        let ww: Int = width / 5
        let wh: Int = Swift.max(8, floorLine / 2)
        img.fillRect(wx - 2, wy - 2, ww + 4, wh + 4, VColor(hex: "#F4F4F0"))
        let skyA: VColor = night ? VColor(hex: "#0B1430") : VColor(hex: "#7EC3F2")
        let skyB: VColor = night ? VColor(hex: "#25325A") : VColor(hex: "#CDEBFF")
        for y in 0..<wh {
            for x in 0..<ww { img.plot(wx + x, wy + y, Dither.band(skyA, skyB, Double(y) / Double(wh), steps: 4, x: x, y: y).bytes) }
        }
        img.fillRect(wx + ww / 2, wy, 1, wh, VColor(hex: "#F4F4F0"))
        img.fillRect(wx, wy + wh / 2, ww, 1, VColor(hex: "#F4F4F0"))
        // A picture frame.
        let px: Int = wx - ww
        img.fillRect(px, wy + 4, ww / 2, wh / 2, VColor(hex: "#B8860B"))
        img.fillRect(px + 1, wy + 5, ww / 2 - 2, wh / 2 - 2, VColor(hex: "#6FA8DC"))
        img.fillRect(px + 1, wy + 5 + wh / 4, ww / 2 - 2, wh / 4 - 2, VColor(hex: "#5E9E5A"))
    }

    private func drawDungeonWall(_ img: inout PixelImage, cam: StageCamera, look: EnvironmentLook, time: Double, seed: UInt64) {
        let floorLine: Int = Int(cam.horizonY.rounded())
        let tile: PixelImage = cachedTile("brick", base: VColor(hex: "#4A4452"), alt: VColor(hex: "#3A3541"), seed: seed)
        let off: Int = Int(cam.scroll(depth: 10).rounded())
        for y in 0..<Swift.max(Swift.min(floorLine, height), 0) {
            for x in 0..<width {
                let tx: Int = ((x + off) % 16 + 16) % 16
                let p = tile.pixel(tx, y % 16)
                // Mortar of this wall is dark, not light.
                let isMortar: Bool = p.r > 150
                let c: (UInt8, UInt8, UInt8, UInt8) = isMortar ? (40, 36, 46, 255) : (p.r, p.g, p.b, 255)
                img.plot(x, y, c)
            }
        }
        // Torches with flickering light.
        let spacing: Int = 96
        var x0: Int = -((off % spacing) + spacing) % spacing + 40
        while x0 < width + 20 {
            let flick: Double = 0.75 + 0.25 * sin(time * 13 + Double(x0)) * sin(time * 7.3)
            let ty: Int = Swift.max(6, floorLine / 3)
            img.fillDisc(Double(x0), Double(ty), 22 * flick, VColor(hex: "#FFB45A").withAlpha(0.12))
            img.fillDisc(Double(x0), Double(ty), 11 * flick, VColor(hex: "#FFB45A").withAlpha(0.16))
            if let torch = PixelArt.sprites["torch"] {
                let fr: Int = Int(time * 8) % Swift.max(torch.frames.count, 1)
                let pal = PixelArt.palette(color: VColor(hex: "#8B5A3C"), accent: VColor(hex: "#FFB347"), seed: 0)
                img.blit(PixelArt.render(torch, frame: fr, palette: pal, flip: false), x: x0 - torch.width / 2, y: ty - 6)
            }
            x0 += spacing
        }
    }

    private func drawNebula(_ img: inout PixelImage, seed: UInt64) {
        let a: VColor = VColor(hex: "#6B2D8F")
        let b: VColor = VColor(hex: "#1E5A9C")
        for y in stride(from: 0, to: height, by: 1) {
            for x in stride(from: 0, to: width, by: 1) {
                let n: Double = VideoNoise.fractal(Double(x) / 70, Double(y) / 50, octaves: 3, seed: seed)
                if n < 0.55 { continue }
                let k: Double = ((n - 0.55) * 2.2).clamped(0, 0.45)
                if k < Dither.threshold(x, y) * 0.45 { continue }
                let c: VColor = a.mixed(b, VideoNoise.value(Double(x) / 40, Double(y) / 40, seed: seed &+ 1))
                img.plot(x, y, c.withAlpha(0.35).bytes)
            }
        }
    }

    private func drawPlanetDisc(_ img: inout PixelImage, cx: Double, cy: Double, r: Double, base: VColor, band: VColor, seed: UInt64, ring: Bool) {
        let x0: Int = Int(cx - r - 1)
        let x1: Int = Int(cx + r + 1)
        let y0: Int = Int(cy - r - 1)
        let y1: Int = Int(cy + r + 1)
        if ring {
            for k in 0..<2 {
                let rr: Double = r * (1.45 + Double(k) * 0.12)
                for a in stride(from: Double.pi, to: 2 * Double.pi, by: 0.02) {
                    img.plot(Int(cx + cos(a) * rr), Int(cy + sin(a) * rr * 0.28), VColor(hex: "#E8D3A8").withAlpha(0.8).bytes)
                }
            }
        }
        guard y1 >= y0, x1 >= x0 else { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let dx: Double = (Double(x) + 0.5 - cx) / r
                let dy: Double = (Double(y) + 0.5 - cy) / r
                let d2: Double = dx * dx + dy * dy
                if d2 > 1 { continue }
                let bandN: Double = VideoNoise.value(0, (dy + 1) * 4, seed: seed)
                var c: VColor = base.mixed(band, bandN)
                // Light from the upper left, dithered terminator.
                let light: Double = (-dx * 0.6 - dy * 0.5 + (1 - d2).squareRoot() * 0.6)
                if light < 0.15 + Dither.threshold(x, y) * 0.25 { c = c.scaled(0.55) }
                img.plot(x, y, c.bytes)
            }
        }
        if ring {
            for k in 0..<2 {
                let rr: Double = r * (1.45 + Double(k) * 0.12)
                for a in stride(from: 0, to: Double.pi, by: 0.02) {
                    img.plot(Int(cx + cos(a) * rr), Int(cy + sin(a) * rr * 0.28), VColor(hex: "#F2E2BE").bytes)
                }
            }
        }
    }

    // MARK: Ground

    private struct GroundStyle {
        public var kind: String
        public var base: VColor
        public var alt: VColor
        /// Water beyond this depth (world z), if any.
        public var waterBeyond: Double?
        public var road: Bool
        public var noGround: Bool
    }

    private func groundStyle(_ setting: String, look: EnvironmentLook) -> GroundStyle {
        switch setting {
        case "space", "sky": return GroundStyle(kind: "grass", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: true)
        case "ocean": return GroundStyle(kind: "water", base: look.water, alt: look.water.scaled(0.85), waterBeyond: nil, road: false, noGround: false)
        case "beach": return GroundStyle(kind: "sand", base: look.ground, alt: look.groundAlt, waterBeyond: -7, road: false, noGround: false)
        case "lake": return GroundStyle(kind: "grass", base: look.ground, alt: look.groundAlt, waterBeyond: -6, road: false, noGround: false)
        case "desert", "mars", "underwater": return GroundStyle(kind: "sand", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: false)
        case "snow": return GroundStyle(kind: "snow", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: false)
        case "moon": return GroundStyle(kind: "dirt", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: false)
        case "city": return GroundStyle(kind: "stone", base: look.groundAlt, alt: look.ground, waterBeyond: nil, road: true, noGround: false)
        case "dungeon": return GroundStyle(kind: "stone", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: false)
        case "room": return GroundStyle(kind: "wood", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: false)
        case "volcano": return GroundStyle(kind: "dirt", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: false)
        case "road": return GroundStyle(kind: "grass", base: look.groundAlt, alt: look.groundAlt.scaled(0.88), waterBeyond: nil, road: true, noGround: false)
        default: return GroundStyle(kind: "grass", base: look.ground, alt: look.groundAlt, waterBeyond: nil, road: false, noGround: false)
        }
    }

    private func drawGround(_ img: inout PixelImage, cam: StageCamera, look: EnvironmentLook, setting: String, time: Double, seed: UInt64, frame: VideoFrame) {
        let style: GroundStyle = groundStyle(setting, look: look)
        if style.noGround {
            if setting == "sky" { drawCloudSea(&img, cam: cam, look: look, time: time, seed: seed) }
            return
        }
        let leadHeight: Double = frame.lead.map { VideoKinds.height($0.track) } ?? 1
        // A tile is about as large as the lead (so small heroes still read the ground's texture).
        let tileSize: Double = (leadHeight * 1.1).clamped(0.35, 6)
        let frameIndex: Int = Int(time * 6)
        let tile: PixelImage = cachedTile(style.kind, base: style.base, alt: style.alt, seed: seed, frame: style.kind == "water" ? frameIndex % 8 : 0)
        let water: PixelImage? = style.waterBeyond != nil ? cachedTile("water", base: look.water, alt: look.water.scaled(0.85), seed: seed, frame: frameIndex % 8) : nil
        let fog: VColor = look.fog
        let fogDensity: Double = look.fogDensity
        let startRow: Int = Swift.max(0, Int(cam.horizonY.rounded(.up)))
        guard startRow < height else { return }
        let roadHalf: Double = Swift.max(leadHeight * 1.6, 2.2)
        // Average colour of the tile: far rows fade to it instead of shimmering (a cheap mip level).
        var avg: (Int, Int, Int) = (0, 0, 0)
        var i4: Int = 0
        while i4 < tile.rgba.count {
            avg.0 += Int(tile.rgba[i4]); avg.1 += Int(tile.rgba[i4 + 1]); avg.2 += Int(tile.rgba[i4 + 2])
            i4 += 4
        }
        let texels: Int = Swift.max(tile.rgba.count / 4, 1)
        avg = (avg.0 / texels, avg.1 / texels, avg.2 / texels)
        let lavaGlow: Double = 0.6 + 0.4 * sin(time * 2.2)
        func groundRows(_ tp: UnsafeBufferPointer<UInt8>) {
            for y in startRow..<height {
                guard let depth = cam.groundDepth(row: Double(y) + 0.5) else { continue }
                let z: Double = cam.eye.z - depth
                let fogK: Double = (1 - exp(-depth * fogDensity * 0.012)).clamped(0, 0.85)
                let fogB = fog.bytes
                let fk: Int = Int(fogK * 256)
                let ifk: Int = 256 - fk
                let vz: Double = (z / tileSize * 16).rounded(.down)
                let v: Int = ((Int(vz) % 16) + 16) % 16
                let footprint: Double = depth * 16 / (cam.focal * tileSize)
                let mip: Int = Int(((footprint - 1.2) / 2.5).clamped(0, 0.9) * 256)
                let imip: Int = 256 - mip
                let useWater: Bool = style.waterBeyond.map { z < $0 } ?? false
                let shore: Bool = style.waterBeyond.map { abs(z - $0) < tileSize * 0.12 } ?? false
                for x in 0..<width {
                    let wx: Double = cam.worldX(screenX: Double(x) + 0.5, depth: depth)
                    let u: Int = ((Int((wx / tileSize * 16).rounded(.down)) % 16) + 16) % 16
                    var r: Int
                    var g: Int
                    var b: Int
                    if useWater, let wt = water {
                        let p = wt.pixel(u, v)
                        r = Int(p.r); g = Int(p.g); b = Int(p.b)
                    } else {
                        let i: Int = (v * 16 + u) * 4
                        r = Int(tp[i]); g = Int(tp[i + 1]); b = Int(tp[i + 2])
                    }
                    if mip > 0 && !useWater {
                        r = (r * imip + avg.0 * mip) >> 8
                        g = (g * imip + avg.1 * mip) >> 8
                        b = (b * imip + avg.2 * mip) >> 8
                    }
                    if shore {
                        r = 245; g = 248; b = 250
                    }
                    if style.road {
                        let az: Double = abs(z - (-roadHalf * 0.2))
                        if az < roadHalf {
                            let asphalt: Bool = az < roadHalf * 0.92
                            r = asphalt ? 70 : 205; g = asphalt ? 72 : 205; b = asphalt ? 78 : 200
                            // Dashed centre line.
                            if az < roadHalf * 0.05 && Int((wx / (roadHalf * 1.2)).rounded(.down)) % 2 == 0 { r = 240; g = 220; b = 120 }
                        }
                    }
                    if setting == "volcano" {
                        let crack: Double = VideoNoise.ridged(wx / 3, z / 3, octaves: 2, seed: seed)
                        if crack > 0.93 {
                            r = Int(255 * lavaGlow); g = Int(110 * lavaGlow); b = 30
                        }
                    }
                    if setting == "moon" {
                        let crater: Double = VideoNoise.value(wx / 2.5, z / 2.5, seed: seed &+ 11)
                        if crater > 0.78 { r = r * 3 / 4; g = g * 3 / 4; b = b * 3 / 4 }
                    }
                    r = (r * ifk + Int(fogB.0) * fk) >> 8
                    g = (g * ifk + Int(fogB.1) * fk) >> 8
                    b = (b * ifk + Int(fogB.2) * fk) >> 8
                    img.plot(x, y, (UInt8(r), UInt8(g), UInt8(b), 255))
                }
            }
        }
        tile.rgba.withUnsafeBufferPointer { (tp: UnsafeBufferPointer<UInt8>) -> Void in groundRows(tp) }
        // A bright rim along the horizon for depth.
        if startRow < height && fogDensity > 0 {
            img.fillRect(0, startRow, width, 1, fog.withAlpha(0.5))
        }
    }

    private func drawCloudSea(_ img: inout PixelImage, cam: StageCamera, look: EnvironmentLook, time: Double, seed: UInt64) {
        let startRow: Int = Swift.max(0, Int(cam.horizonY.rounded(.up)))
        guard startRow < height else { return }
        let light: VColor = VColor(hex: "#FFFFFF")
        let shade: VColor = look.skyHorizon.mixed(VColor(hex: "#C9D6E8"), 0.5)
        for y in startRow..<height {
            let depthK: Double = Double(y - startRow) / Double(Swift.max(height - startRow, 1))
            for x in 0..<width {
                let n: Double = VideoNoise.fractal((Double(x) + cam.scroll(depth: 40 / (depthK + 0.05)) * 0.3 + time * 3) / (14 + depthK * 30),
                                                   Double(y) / (5 + depthK * 12), octaves: 3, seed: seed)
                let c: VColor = n > 0.5 ? light : shade
                img.plot(x, y, c.mixed(look.skyHorizon, (1 - depthK) * 0.5).bytes)
            }
        }
    }

    private func cachedTile(_ kind: String, base: VColor, alt: VColor, seed: UInt64, frame: Int = 0) -> PixelImage {
        let key: String = "\(kind)|\(base.hexString)|\(alt.hexString)|\(frame)"
        if let t = tileCache[key] { return t }
        let t: PixelImage = PixelArt.tile(kind, base: base, alt: alt, seed: seed % 997, frame: frame)
        tileCache[key] = t
        return t
    }

    // MARK: Props

    public struct Prop {
        public var sprite: String
        public var position: P3
        public var color: String
        public var size: Double
        public var seed: UInt64

        public init(sprite: String, position: P3, color: String, size: Double, seed: UInt64) {
            self.sprite = sprite
            self.position = position
            self.color = color
            self.size = size
            self.seed = seed
        }
    }

    /// Scenery on the ground: trees, bushes, rocks, flowers, grass, mushrooms, cacti…
    private func props(cam: StageCamera, frame: VideoFrame, setting: String, seed: UInt64) -> [Prop] {
        let choices: [(String, Double, String)]   // sprite, world height, colour
        switch setting {
        case "forest": choices = [("tree", 5, "green"), ("pine", 5, "darkgreen"), ("bush", 0.9, "green"), ("mushroom", 0.35, "red"), ("rock", 0.5, "gray"), ("grass", 0.3, "green")]
        case "meadow", "village", "castle", "road": choices = [("flower", 0.4, "pink"), ("flower", 0.4, "yellow"), ("bush", 0.9, "green"), ("tree", 4.5, "green"), ("grass", 0.3, "green"), ("rock", 0.45, "gray")]
        case "lake": choices = [("tree", 5, "darkgreen"), ("rock", 0.7, "gray"), ("bush", 0.8, "green"), ("grass", 0.3, "green")]
        case "mountains": choices = [("pine", 5, "darkgreen"), ("rock", 0.7, "gray"), ("bush", 0.8, "green"), ("grass", 0.3, "green")]
        case "beach": choices = [("rock", 0.5, "gray"), ("grass", 0.35, "green")]
        case "desert", "mars": choices = [("rock", 0.7, setting == "mars" ? "brown" : "beige"), ("rock", 1.2, "brown")]
        case "snow": choices = [("snowpine", 4.5, "darkgreen"), ("snowpine", 3.5, "darkgreen"), ("rock", 0.6, "silver")]
        case "moon": choices = [("rock", 0.6, "gray"), ("rock", 1.0, "darkgray")]
        case "volcano": choices = [("rock", 0.9, "black"), ("rock", 0.6, "darkgray")]
        case "dungeon": choices = [("chest", 0.6, "brown"), ("rock", 0.5, "gray"), ("torch", 1.2, "brown")]
        case "underwater": choices = [("rock", 0.8, "gray"), ("grass", 0.8, "green"), ("grass", 0.6, "teal")]
        case "city": choices = []
        default: choices = [("bush", 0.8, "green"), ("grass", 0.3, "green"), ("flower", 0.4, "pink")]
        }
        guard !choices.isEmpty else { return [] }
        let leadHeight: Double = frame.lead.map { VideoKinds.height($0.track) } ?? 1
        let cell: Double = Swift.max(1.0, leadHeight * 2.6)
        let refDepth: Double = cam.eye.z - (frame.lead?.pose.position.z ?? 0)
        let visibleHalf: Double = Double(width) / 2 * refDepth / cam.focal + cell * 4
        let first: Int = Int(((cam.eye.x - visibleHalf * 2.5) / cell).rounded(.down))
        let last: Int = Int(((cam.eye.x + visibleHalf * 2.5) / cell).rounded(.up))
        guard last > first, last - first < 600 else { return [] }
        var out: [Prop] = []
        for c in first...last {
            for row in 0..<3 {
                let h1: Double = VideoRandom.hash(c, row * 13 + 1, seed)
                let density: Double = row == 0 ? 0.25 : (row == 1 ? 0.5 : 0.7)
                if h1 > density { continue }
                let pick: Int = Int(VideoRandom.hash(c, row * 13 + 2, seed) * Double(choices.count)) % choices.count
                let choice = choices[pick]
                // Big props stay behind the action; small ones may sit in front.
                if row == 0 && choice.1 > leadHeight * 1.2 { continue }
                let zBand: Double
                switch row {
                case 0: zBand = cell * (0.8 + VideoRandom.hash(c, row * 13 + 3, seed) * 0.6)
                case 1: zBand = -cell * (1.0 + VideoRandom.hash(c, row * 13 + 3, seed) * 1.5)
                default: zBand = -cell * (3.0 + VideoRandom.hash(c, row * 13 + 3, seed) * 5)
                }
                let x: Double = (Double(c) + VideoRandom.hash(c, row * 13 + 4, seed)) * cell
                let z: Double = (frame.lead?.pose.position.z ?? 0) + zBand
                if z > cam.eye.z - 0.5 { continue }
                let seedValue: Int = abs(c) * 7 + row
                let propSeed: UInt64 = UInt64(seedValue)
                out.append(Prop(sprite: choice.0, position: P3(x, 0, z), color: choice.2, size: choice.1, seed: propSeed))
            }
        }
        return out
    }

    public static let plants: Set<String> = ["tree", "pine", "snowpine", "bush", "grass"]

    private func drawProp(_ img: inout PixelImage, prop: Prop, at sp: StagePoint, look: EnvironmentLook, night: Bool) {
        guard let sprite = PixelArt.sprites[prop.sprite] else { return }
        let rows: Int = spriteHeight(sprite)
        let px: Double = prop.size * sp.scale
        let s: Int = Swift.max(1, Swift.min(Int((px / Double(rows)).rounded()), maxScale))
        if px < 2.5 { return }
        let colour: VColor = VColor.named(prop.color) ?? look.foliage
        let key: String = "prop|\(prop.sprite)|\(colour.hexString)|\(night)"
        let image: PixelImage
        if let cached = spriteCache[key] {
            image = cached
        } else {
            let pal = PixelArt.palette(color: colour, accent: VColor(hex: "#F2C14E"), seed: prop.seed, foliage: PixelRenderer.plants.contains(prop.sprite) ? colour : look.foliage, night: night)
            image = PixelArt.render(sprite, frame: 0, palette: pal, flip: prop.seed % 2 == 0)
            spriteCache[key] = image
        }
        let x: Int = Int(sp.x.rounded()) - sprite.width * s / 2
        let y: Int = Int(sp.y.rounded()) - sprite.height * s
        // Distant props fade into the fog.
        let fogK: Double = (1 - exp(-sp.depth * look.fogDensity * 0.012)).clamped(0, 0.8)
        img.blit(image, x: x, y: y, scale: s, opacity: 1, tint: look.fog, tintAmount: fogK)
    }

    // MARK: Actors

    private var maxScale: Int { Swift.max(2, height / 45) }

    private func spriteHeight(_ sprite: PixelSprite) -> Int {
        if let h = spriteHeights[sprite.name] { return h }
        var top: Int = sprite.height
        var bottom: Int = 0
        for (y, row) in sprite.frames[0].enumerated() where row.contains(where: { $0 != "." }) {
            top = Swift.min(top, y)
            bottom = Swift.max(bottom, y)
        }
        let h: Int = Swift.max(bottom - top + 1, 1)
        spriteHeights[sprite.name] = h
        return h
    }

    private func drawActor(_ img: inout PixelImage, actor: PosedActor, at sp: StagePoint, cam: StageCamera, look: EnvironmentLook, night: Bool, frame: VideoFrame) {
        let track: ActorTrack = actor.track
        let pose: ActorPose = actor.pose
        let heightM: Double = VideoKinds.height(track) * pose.growth
        if track.kind == "planet" {
            let r: Double = heightM * 0.5 * sp.scale
            drawPlanetDisc(&img, cx: sp.x, cy: sp.y - r, r: r, base: VColor(hex: track.color), band: VColor(hex: track.accent), seed: UInt64(track.id), ring: true)
            return
        }
        if track.kind == "castle" {
            drawCastle(&img, cam: cam, position: pose.position, look: look, night: night)
            return
        }
        let name: String = PixelArt.spriteName(for: track.kind)
        guard let sprite = PixelArt.sprites[name] else { return }
        let rows: Int = spriteHeight(sprite)
        let px: Double = heightM * sp.scale
        if px < 1 { return }
        // The cast stays readable (at least double size); extras may be small.
        let minimum: Int = track.id < 90 ? 2 : 1
        let s: Int = Swift.max(minimum, Swift.min(Int((px / Double(rows)).rounded()), maxScale + 1))
        let moving: Bool = pose.speed > 0.08
        let frameIndex: Int = PixelArt.frame(sprite, action: track.action(at: frame.local), moving: moving, phase: pose.phase)
        var facingRight: Bool = pose.facingRight
        if pose.spin != 0 { facingRight = cos(pose.spin) >= 0 ? pose.facingRight : !pose.facingRight }
        let key: String = "\(name)|\(track.color)|\(track.accent)|\(frameIndex)|\(facingRight)|\(track.id % 5)|\(night)"
        let image: PixelImage
        if let cached = spriteCache[key] {
            image = cached
        } else {
            image = PixelArt.image(kind: track.kind, color: track.color, accent: track.accent, frame: frameIndex,
                                   flip: !facingRight, seed: UInt64(track.id), foliage: look.foliage, night: night)
            spriteCache[key] = image
        }
        let bobPx: Int = Int((pose.bob * sp.scale).rounded())
        let x: Int = Int(sp.x.rounded()) - sprite.width * s / 2
        let groundY: Int = Int(sp.y.rounded())
        let y: Int = groundY - sprite.height * s - bobPx
        // Shadow on the ground (fainter when high up).
        let air: Double = pose.position.y + pose.bob
        if !look.space && frame.shot.setting != "sky" {
            let shadowK: Double = (1 - air / Swift.max(heightM * 3, 0.5)).clamped(0, 1)
            if shadowK > 0.05, let ground = cam.project(P3(pose.position.x, 0, pose.position.z)) {
                let w: Double = Double(sprite.width * s) * 0.36 * (0.6 + 0.4 * shadowK)
                img.fillDisc(ground.x, ground.y - 0.5, w, VColor(0, 0, 0, 0.28 * shadowK), ry: Swift.max(1, w * 0.25))
            }
        }
        let fogK: Double = (1 - exp(-sp.depth * look.fogDensity * 0.012)).clamped(0, 0.7)
        img.blit(image, x: x, y: y, scale: s, opacity: 1, tint: look.fog, tintAmount: fogK)
    }

    // MARK: Particles

    private func drawParticles(_ img: inout PixelImage, cam: StageCamera, frame: VideoFrame) {
        let particles: [VideoParticle] = VideoParticles.particles(frame, seed: plan.seed &+ UInt64(frame.shotIndex) &* 101)
        let W: Double = Double(width)
        let H: Double = Double(height)
        for p in particles {
            var x: Double
            var y: Double
            var size: Double
            var tail: (Double, Double) = (0, 0)
            if p.screen {
                x = p.position.x * W
                y = p.position.y * H
                size = Swift.max(p.size * H, 1)
                tail = (p.tail.x * H, -p.tail.y * H)
            } else {
                guard let sp = cam.project(p.position) else { continue }
                x = sp.x
                y = sp.y
                size = p.size * sp.scale
                tail = (p.tail.x * sp.scale, -p.tail.y * sp.scale)
            }
            let c: VColor = p.color.withAlpha(p.color.a * p.alpha.clamped(0, 1))
            switch p.shape {
            case .dot, .flake, .spark:
                let r: Double = Swift.max(size * 0.5, 0.5)
                if r < 1 { img.plot(Int(x), Int(y), c.bytes) } else { img.fillDisc(x, y, r, c) }
                let tailLength: Double = abs(tail.0) + abs(tail.1)
                if p.shape == .spark && tailLength > 1 {
                    img.line(Int(x), Int(y), Int(x + tail.0), Int(y + tail.1), c.withAlpha(c.a * 0.6))
                }
            case .streak:
                img.line(Int(x), Int(y), Int(x + tail.0), Int(y + tail.1), c)
            case .rect:
                let s: Int = Swift.max(1, Int(size.rounded()))
                let wide: Bool = sin(p.rotation) > 0
                img.fillRect(Int(x), Int(y), wide ? s + 1 : s, wide ? s : s + 1, c)
            case .star:
                let r: Int = Swift.max(1, Int(size.rounded()))
                img.plot(Int(x), Int(y), c.bytes)
                for k in 1...r {
                    let a: VColor = c.withAlpha(c.a * (1 - Double(k - 1) / Double(r + 1)))
                    img.plot(Int(x) + k, Int(y), a.bytes)
                    img.plot(Int(x) - k, Int(y), a.bytes)
                    img.plot(Int(x), Int(y) + k, a.bytes)
                    img.plot(Int(x), Int(y) - k, a.bytes)
                }
            case .heart:
                if let heart = PixelArt.sprites["heart"] {
                    let pal = PixelArt.palette(color: p.color, accent: p.color, seed: 0)
                    let s: Int = Swift.max(1, Int((size / Double(heart.height)).rounded()))
                    img.blit(PixelArt.render(heart, frame: 0, palette: pal, flip: false), x: Int(x) - heart.width * s / 2, y: Int(y) - heart.height * s / 2,
                             scale: s, opacity: p.alpha)
                }
            case .puff, .flame, .glow:
                let r: Double = Swift.max(size * 0.5, 1)
                if p.shape == .glow { img.fillDisc(x, y, r * 1.6, c.withAlpha(c.a * 0.3)) }
                img.fillDisc(x, y, r, c)
                if p.shape == .flame { img.fillDisc(x, y - r * 0.2, r * 0.5, VColor(hex: "#FFF7D6").withAlpha(c.a)) }
            case .bubble:
                let r: Double = Swift.max(size * 0.5, 1.5)
                for a in stride(from: 0.0, to: 2 * Double.pi, by: 0.5) {
                    img.plot(Int(x + cos(a) * r), Int(y + sin(a) * r), c.bytes)
                }
                img.plot(Int(x - r * 0.4), Int(y - r * 0.4), VColor.white.withAlpha(c.a).bytes)
            case .leaf, .petal:
                let r: Int = Swift.max(1, Int(size.rounded()))
                img.fillRect(Int(x), Int(y), r + (cos(p.rotation) > 0 ? 1 : 0), r, c)
            case .glyph:
                drawGlyph(&img, p.glyph, x: x, y: y, size: size, color: c)
            case .bolt:
                var prev: StagePoint? = nil
                for q in p.points {
                    guard let sp = cam.project(q) else { continue }
                    if let a = prev {
                        img.line(Int(a.x), Int(a.y), Int(sp.x), Int(sp.y), c)
                        img.line(Int(a.x) + 1, Int(a.y), Int(sp.x) + 1, Int(sp.y), c.withAlpha(c.a * 0.5))
                    }
                    prev = sp
                }
            case .note:
                drawGlyph(&img, "♪", x: x, y: y, size: size, color: c)
            }
        }
    }

    /// Tiny bitmap glyphs for speech symbols.
    public static let glyphs: [String: [String]] = [
        "!": [".##.", ".##.", ".##.", ".##.", "....", ".##."],
        "?": [".##.", "#..#", "...#", "..#.", "....", "..#."],
        "Z": ["####", "...#", "..#.", ".#..", "#...", "####"],
        "♪": ["..##", "..#.", "..#.", "###.", "###.", ".#.."],
    ]

    private func drawGlyph(_ img: inout PixelImage, _ g: String, x: Double, y: Double, size: Double, color: VColor) {
        guard let rows = PixelRenderer.glyphs[g] else { return }
        let s: Int = Swift.max(1, Int((size / Double(rows.count)).rounded()))
        let x0: Int = Int(x) - 2 * s
        let y0: Int = Int(y) - rows.count * s
        let outline: VColor = VColor(0.1, 0.1, 0.14, color.a)
        for pass in 0..<2 {
            for (ry, row) in rows.enumerated() {
                for (rx, ch) in row.enumerated() where ch == "#" {
                    if pass == 0 {
                        img.fillRect(x0 + rx * s - 1, y0 + ry * s - 1, s + 2, s + 2, outline)
                    } else {
                        img.fillRect(x0 + rx * s, y0 + ry * s, s, s, color)
                    }
                }
            }
        }
    }

    // MARK: Grading and transitions

    private func grade(_ img: inout PixelImage, frame: VideoFrame, night: Bool) {
        let look: EnvironmentLook = frame.look
        if night && !look.space { img.wash(VColor(hex: "#101838"), 0.32) }
        if frame.shot.timeOfDay == "sunset" { img.wash(VColor(hex: "#FF9A4A"), 0.1) }
        if look.underwater { img.wash(VColor(hex: "#0E5A80"), 0.18) }
        if look.precipitation == "rain" || frame.shot.weather == "storm" { img.wash(VColor(hex: "#3A4250"), 0.18) }
        if frame.shot.weather == "fog" { img.wash(look.fog, 0.28) }
        let flash: Double = Swift.max(frame.lightningFlash * 0.55, frame.hitFlash * 0.5)
        if flash > 0 { img.wash(.white, flash) }
        if frame.shot.transitionIn == .iris && frame.local < 0.7 {
            iris(&img, frame: frame, progress: frame.local / 0.7)
        }
        if frame.fade > 0 { img.wash(frame.fadeWhite ? .white : .black, frame.fade) }
    }

    /// The classic circle opening at the start of a scene.
    private func iris(_ img: inout PixelImage, frame: VideoFrame, progress: Double) {
        let cx: Double = Double(width) / 2
        let cy: Double = Double(height) / 2
        let maxR: Double = (cx * cx + cy * cy).squareRoot()
        let r: Double = Ease.easeInOut.apply(progress.clamped(0, 1)) * maxR
        let r2: Double = r * r
        let black: (UInt8, UInt8, UInt8, UInt8) = (8, 8, 12, 255)
        for y in 0..<height {
            let dy: Double = Double(y) + 0.5 - cy
            for x in 0..<width {
                let dx: Double = Double(x) + 0.5 - cx
                if dx * dx + dy * dy > r2 { img.plot(x, y, black) }
            }
        }
    }
}
