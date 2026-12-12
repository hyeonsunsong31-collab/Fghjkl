import Foundation

/// The pixel sprites that stand in the lit 3D sets of the HD-2D style: which drawing of a
/// character to show at a moment (walk frame, facing left or right on screen), trimmed so
/// its feet touch the ground, and the light it takes from the scene. Both the CPU and the
/// GPU renderers use it, so the two show the same characters.
public final class SpriteBoard {
    public struct Sprite {
        public var image: PixelImage
        /// Rows from the top of the head to the feet (the picture can have empty rows above).
        public var rows: Int
        /// Same key, same picture: for caching textures.
        public var key: String

        public init(image: PixelImage, rows: Int, key: String) {
            self.image = image
            self.rows = rows
            self.key = key
        }
    }

    private var cache: [String: (PixelImage, Int)] = [:]

    /// Big set pieces stay 3D models even in the HD-2D style.
    public static func usesSprite(_ kind: String) -> Bool { !["castle", "house", "tree", "planet"].contains(kind) }

    /// The drawing of `actor` at shot time `local`, facing the way it moves as seen from a
    /// camera whose right-hand direction is `right`.
    public func sprite(_ actor: PosedActor, local: Double, right: SIMD3<Float>, foliage: VColor, night: Bool) -> Sprite? {
        let track: ActorTrack = actor.track
        let pose: ActorPose = actor.pose
        let name: String = PixelArt.spriteName(for: track.kind)
        guard let sheet = PixelArt.sprites[name] else { return nil }
        let moving: Bool = pose.speed > 0.08
        let frameIndex: Int = PixelArt.frame(sheet, action: track.action(at: local), moving: moving, phase: pose.phase)
        let heading = SIMD3<Float>(Float(sin(pose.heading)), 0, Float(cos(pose.heading)))
        var facingRight: Bool = heading.x * right.x + heading.z * right.z >= 0
        if pose.spin != 0 && cos(pose.spin) < 0 { facingRight = !facingRight }
        let key: String = "\(name)|\(track.color)|\(track.accent)|\(frameIndex)|\(facingRight)|\(track.id % 5)|\(night)"
        if let hit = cache[key] { return Sprite(image: hit.0, rows: hit.1, key: key) }
        var image: PixelImage = PixelArt.image(kind: track.kind, color: track.color, accent: track.accent, frame: frameIndex, flip: !facingRight,
                                               seed: UInt64(track.id), foliage: foliage, night: night)
        // Trim empty rows below the feet so the sprite stands on the ground.
        var bottom: Int = 0
        var top: Int = image.height
        for y in 0..<image.height {
            for x in 0..<image.width where image.rgba[(y * image.width + x) * 4 + 3] > 127 {
                bottom = Swift.max(bottom, y)
                top = Swift.min(top, y)
            }
        }
        if bottom + 1 < image.height {
            var cropped = PixelImage(width: image.width, height: bottom + 1)
            for y in 0...bottom {
                for x in 0..<image.width {
                    let s: Int = (y * image.width + x) * 4
                    for c in 0..<4 { cropped.rgba[s + c] = image.rgba[s + c] }
                }
            }
            image = cropped
        }
        let rows: Int = Swift.max(bottom - top + 1, 1)
        cache[key] = (image, rows)
        return Sprite(image: image, rows: rows, key: key)
    }

    /// Sprites take the scene's light: the sky's light plus some sun, never pitch dark.
    public static func tint(_ light: Light3D) -> SIMD3<Float> {
        var tint: SIMD3<Float> = light.skyAmbient * 0.75 + light.sun * 0.45
        let peak: Float = Swift.max(tint.x, Swift.max(tint.y, tint.z))
        if peak > 1.25 { tint = tint * (1.25 / peak) }
        return SIMD3<Float>(Swift.max(tint.x, 0.25), Swift.max(tint.y, 0.25), Swift.max(tint.z, 0.25))
    }

    public init() {}
}
