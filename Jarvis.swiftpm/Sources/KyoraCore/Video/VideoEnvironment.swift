import Foundation

/// The light and colours of a place at a time of day in some weather. Every renderer
/// takes its sky, sun, fog and ground colours from here, so a scene keeps its look when
/// the style changes.
public struct EnvironmentLook: Equatable {
    public var skyTop: VColor
    public var skyHorizon: VColor
    /// Sun (or moon) height above the horizon and direction around the scene, in degrees.
    public var sunElevation: Double
    public var sunAzimuth: Double
    public var sunColor: VColor
    public var sunIntensity: Double
    public var ambient: VColor
    public var ambientIntensity: Double
    public var fog: VColor
    /// 0 = clear air … 1 = thick fog.
    public var fogDensity: Double
    public var ground: VColor
    public var groundAlt: VColor
    /// Plants, details and props.
    public var foliage: VColor
    public var water: VColor
    /// Far hills or buildings.
    public var distant: VColor
    /// 0…1.
    public var stars: Double
    public var clouds: Double
    public var showMoon: Bool
    public var underwater: Bool
    public var space: Bool
    public var precipitation: String
    public var lightning: Bool
    /// Overall brightness multiplier for exposure.
    public var exposure: Double
    /// Underground or shut in (a dungeon): lit by torches, the same at any hour.
    public var interior: Bool = false

    public init(skyTop: VColor, skyHorizon: VColor, sunElevation: Double, sunAzimuth: Double, sunColor: VColor, sunIntensity: Double, ambient: VColor, ambientIntensity: Double, fog: VColor, fogDensity: Double, ground: VColor, groundAlt: VColor, foliage: VColor, water: VColor, distant: VColor, stars: Double, clouds: Double, showMoon: Bool, underwater: Bool, space: Bool, precipitation: String, lightning: Bool, exposure: Double, interior: Bool = false) {
        self.skyTop = skyTop
        self.skyHorizon = skyHorizon
        self.sunElevation = sunElevation
        self.sunAzimuth = sunAzimuth
        self.sunColor = sunColor
        self.sunIntensity = sunIntensity
        self.ambient = ambient
        self.ambientIntensity = ambientIntensity
        self.fog = fog
        self.fogDensity = fogDensity
        self.ground = ground
        self.groundAlt = groundAlt
        self.foliage = foliage
        self.water = water
        self.distant = distant
        self.stars = stars
        self.clouds = clouds
        self.showMoon = showMoon
        self.underwater = underwater
        self.space = space
        self.precipitation = precipitation
        self.lightning = lightning
        self.exposure = exposure
        self.interior = interior
    }
}

public enum VideoEnvironment {
    public static func look(setting: String, timeOfDay: String, weather: String) -> EnvironmentLook {
        var l: EnvironmentLook = base(setting)
        apply(time: timeOfDay, to: &l)
        apply(weather: weather, to: &l)
        return l
    }

    /// Daylight look of each place.
    public static func base(_ setting: String) -> EnvironmentLook {
        var l = EnvironmentLook(skyTop: VColor(hex: "#3F8CE8"), skyHorizon: VColor(hex: "#BFE3FA"), sunElevation: 55, sunAzimuth: 35,
                                sunColor: VColor(hex: "#FFF6E0"), sunIntensity: 1.0, ambient: VColor(hex: "#B8D4F0"), ambientIntensity: 0.45,
                                fog: VColor(hex: "#CFE6F7"), fogDensity: 0.12, ground: VColor(hex: "#6DBB4F"), groundAlt: VColor(hex: "#58A33F"),
                                foliage: VColor(hex: "#3F8F3A"), water: VColor(hex: "#3D8FD1"), distant: VColor(hex: "#7FA7C9"), stars: 0,
                                clouds: 0.35, showMoon: false, underwater: false, space: false, precipitation: "", lightning: false, exposure: 1)
        switch setting {
        case "forest":
            l.ground = VColor(hex: "#4E8A3A"); l.groundAlt = VColor(hex: "#3E7330"); l.foliage = VColor(hex: "#2F6B2C")
            l.distant = VColor(hex: "#5F8C6B"); l.fogDensity = 0.22; l.fog = VColor(hex: "#BFD8C8")
        case "beach":
            l.ground = VColor(hex: "#EED9A4"); l.groundAlt = VColor(hex: "#E2C98E"); l.water = VColor(hex: "#2FA6C9")
            l.skyTop = VColor(hex: "#2E8BE0"); l.skyHorizon = VColor(hex: "#CDEFFF"); l.foliage = VColor(hex: "#3E9A4A"); l.distant = VColor(hex: "#6FB7D9")
        case "ocean":
            l.ground = VColor(hex: "#2D7FB8"); l.groundAlt = VColor(hex: "#2A6FA3"); l.water = VColor(hex: "#2373AD")
            l.distant = VColor(hex: "#86B9DB"); l.fogDensity = 0.18
        case "lake":
            l.ground = VColor(hex: "#6BB04E"); l.groundAlt = VColor(hex: "#5C9D45"); l.water = VColor(hex: "#4A8FC2"); l.distant = VColor(hex: "#6E97B5")
        case "underwater":
            l.skyTop = VColor(hex: "#0B3C5D"); l.skyHorizon = VColor(hex: "#1F7FA6"); l.ground = VColor(hex: "#C9B98A"); l.groundAlt = VColor(hex: "#B5A577")
            l.foliage = VColor(hex: "#E2715C"); l.fog = VColor(hex: "#1B6F92"); l.fogDensity = 0.55; l.sunColor = VColor(hex: "#BDEBFF")
            l.sunIntensity = 0.7; l.ambient = VColor(hex: "#3A9CC0"); l.ambientIntensity = 0.6; l.water = VColor(hex: "#1B6F92")
            l.distant = VColor(hex: "#1A5E80"); l.clouds = 0; l.underwater = true
        case "desert":
            l.ground = VColor(hex: "#E3B778"); l.groundAlt = VColor(hex: "#D3A262"); l.skyTop = VColor(hex: "#3B86D6"); l.skyHorizon = VColor(hex: "#F4E3C1")
            l.foliage = VColor(hex: "#7E9B4A"); l.distant = VColor(hex: "#C99A66"); l.fog = VColor(hex: "#F1DDB8"); l.clouds = 0.1; l.sunIntensity = 1.15
        case "mountains":
            l.ground = VColor(hex: "#6E9E52"); l.groundAlt = VColor(hex: "#8A8F86"); l.foliage = VColor(hex: "#3D7038"); l.distant = VColor(hex: "#7E95B5")
            l.fogDensity = 0.2
        case "snow":
            l.ground = VColor(hex: "#F2F6FA"); l.groundAlt = VColor(hex: "#D9E4EE"); l.skyTop = VColor(hex: "#6E9CCB"); l.skyHorizon = VColor(hex: "#E2EDF6")
            l.foliage = VColor(hex: "#2F5E45"); l.distant = VColor(hex: "#A9BFD6"); l.fog = VColor(hex: "#E5EEF6"); l.fogDensity = 0.2
            l.ambient = VColor(hex: "#DCE8F5"); l.ambientIntensity = 0.6
        case "city":
            l.ground = VColor(hex: "#5E6168"); l.groundAlt = VColor(hex: "#6C7078"); l.foliage = VColor(hex: "#4C8C4A"); l.distant = VColor(hex: "#8C9BB0")
            l.skyHorizon = VColor(hex: "#CADBEA"); l.fogDensity = 0.16
        case "village":
            l.ground = VColor(hex: "#79B656"); l.groundAlt = VColor(hex: "#C8A877"); l.foliage = VColor(hex: "#3E8A3C"); l.distant = VColor(hex: "#86A9C2")
        case "castle":
            l.ground = VColor(hex: "#74AE52"); l.groundAlt = VColor(hex: "#9C9A92"); l.foliage = VColor(hex: "#3B7F38"); l.distant = VColor(hex: "#8AA2BF")
        case "dungeon":
            l.skyTop = VColor(hex: "#16131C"); l.skyHorizon = VColor(hex: "#2B2533"); l.ground = VColor(hex: "#57525E"); l.groundAlt = VColor(hex: "#3F3B46")
            l.foliage = VColor(hex: "#5E8F5A"); l.fog = VColor(hex: "#221E28"); l.fogDensity = 0.45; l.sunIntensity = 0.15
            l.sunColor = VColor(hex: "#FFB868"); l.ambient = VColor(hex: "#6A5F7A"); l.ambientIntensity = 0.3; l.distant = VColor(hex: "#2E2935")
            l.clouds = 0; l.exposure = 0.85; l.interior = true
        case "volcano":
            l.skyTop = VColor(hex: "#3A2A2E"); l.skyHorizon = VColor(hex: "#B9583A"); l.ground = VColor(hex: "#3B3132"); l.groundAlt = VColor(hex: "#5A4038")
            l.foliage = VColor(hex: "#FF6A2B"); l.fog = VColor(hex: "#6E4134"); l.fogDensity = 0.35; l.sunColor = VColor(hex: "#FFB27A")
            l.distant = VColor(hex: "#54383A"); l.clouds = 0.6
        case "space", "moon", "mars":
            l.skyTop = VColor(hex: "#02030A"); l.skyHorizon = VColor(hex: "#0A0E24"); l.stars = 1; l.clouds = 0; l.fogDensity = 0
            l.sunColor = VColor(hex: "#FFFFFF"); l.sunIntensity = 1.3; l.ambient = VColor(hex: "#1C2440"); l.ambientIntensity = 0.12
            l.space = true; l.sunElevation = 25; l.distant = VColor(hex: "#1B2244")
            if setting == "moon" {
                l.ground = VColor(hex: "#9C9C9E"); l.groundAlt = VColor(hex: "#7E7E82")
            } else if setting == "mars" {
                l.ground = VColor(hex: "#B5542F"); l.groundAlt = VColor(hex: "#93432A"); l.skyTop = VColor(hex: "#3A2018"); l.skyHorizon = VColor(hex: "#C98A5C")
                l.stars = 0.15; l.fog = VColor(hex: "#C98A5C"); l.fogDensity = 0.18; l.ambient = VColor(hex: "#8A5A40"); l.ambientIntensity = 0.3
            } else {
                l.ground = VColor(hex: "#1A1F33"); l.groundAlt = VColor(hex: "#141829")
            }
        case "sky":
            l.ground = VColor(hex: "#F4F7FB"); l.groundAlt = VColor(hex: "#E1E9F3"); l.clouds = 0.8; l.distant = VColor(hex: "#DCE8F4")
        case "road":
            l.ground = VColor(hex: "#3E4148"); l.groundAlt = VColor(hex: "#6DAA4E"); l.distant = VColor(hex: "#8FAFC9")
        case "room":
            l.skyTop = VColor(hex: "#E9DCC9"); l.skyHorizon = VColor(hex: "#F3EADD"); l.ground = VColor(hex: "#B98B5E"); l.groundAlt = VColor(hex: "#A87B50")
            l.foliage = VColor(hex: "#5E9E5A"); l.fogDensity = 0; l.clouds = 0; l.ambient = VColor(hex: "#F5E6D0"); l.ambientIntensity = 0.65
            l.sunColor = VColor(hex: "#FFE9C7"); l.distant = VColor(hex: "#D9C7AE")
        default:
            break
        }
        return l
    }

    public static func apply(time: String, to l: inout EnvironmentLook) {
        // Space and underground places look the same at any hour; under water only night
        // changes it.
        if l.space || l.interior { return }
        if l.underwater && time != "night" { return }
        switch time {
        case "morning":
            l.sunElevation = 12
            l.sunAzimuth = -60
            l.sunColor = VColor(hex: "#FFD2A1")
            l.skyTop = l.skyTop.mixed(VColor(hex: "#7FA6E0"), 0.5)
            l.skyHorizon = VColor(hex: "#FFD6B0")
            l.fog = l.fog.mixed(VColor(hex: "#FFDCC2"), 0.5)
            l.fogDensity = Swift.max(l.fogDensity, 0.2)
            l.ambient = l.ambient.mixed(VColor(hex: "#F3C9B0"), 0.4)
            l.exposure *= 0.95
        case "sunset":
            l.sunElevation = 5
            l.sunAzimuth = 70
            l.sunColor = VColor(hex: "#FF9A52")
            l.sunIntensity *= 0.85
            l.skyTop = VColor(hex: "#3B3F8F")
            l.skyHorizon = VColor(hex: "#FF8A4C")
            l.fog = VColor(hex: "#E99A72")
            l.ambient = VColor(hex: "#B37A8C")
            l.ground = l.ground.mixed(VColor(hex: "#A0604A"), 0.25)
            l.groundAlt = l.groundAlt.mixed(VColor(hex: "#A0604A"), 0.25)
            l.distant = VColor(hex: "#8C5A78")
            l.water = l.water.mixed(VColor(hex: "#E07A5A"), 0.35)
            l.stars = Swift.max(l.stars, 0.1)
            l.exposure *= 0.9
        case "night":
            l.sunElevation = 40
            l.sunAzimuth = -30
            l.sunColor = VColor(hex: "#9DB4FF")
            l.sunIntensity *= 0.32
            if !l.space {
                l.skyTop = l.underwater ? VColor(hex: "#020D18") : VColor(hex: "#050A1E")
                l.skyHorizon = l.underwater ? VColor(hex: "#06263A") : VColor(hex: "#16234A")
                l.showMoon = !l.underwater
                l.stars = l.underwater ? 0 : 0.9
            }
            l.fog = l.fog.mixed(VColor(hex: "#0C1430"), 0.8)
            l.ambient = VColor(hex: "#3A4A80")
            l.ambientIntensity *= 0.6
            l.ground = l.ground.mixed(VColor(hex: "#101830"), 0.55)
            l.groundAlt = l.groundAlt.mixed(VColor(hex: "#101830"), 0.55)
            l.foliage = l.foliage.mixed(VColor(hex: "#0E1A2E"), 0.5)
            l.distant = l.distant.mixed(VColor(hex: "#0C1226"), 0.7)
            l.water = l.water.mixed(VColor(hex: "#0A1430"), 0.6)
            l.exposure *= 0.85
        default:
            break
        }
    }

    public static func apply(weather: String, to l: inout EnvironmentLook) {
        if l.space { return }
        switch weather {
        case "cloudy":
            l.clouds = 0.9
            l.skyTop = l.skyTop.mixed(VColor(hex: "#8A94A3"), 0.6)
            l.skyHorizon = l.skyHorizon.mixed(VColor(hex: "#B8BEC8"), 0.6)
            l.sunIntensity *= 0.55
            l.ambientIntensity *= 1.15
        case "rain", "storm":
            l.clouds = 1
            l.skyTop = l.skyTop.mixed(VColor(hex: "#4A5260"), 0.75)
            l.skyHorizon = l.skyHorizon.mixed(VColor(hex: "#7D8590"), 0.7)
            l.fog = l.fog.mixed(VColor(hex: "#8A929C"), 0.6)
            l.fogDensity = Swift.max(l.fogDensity, 0.35)
            l.sunIntensity *= 0.35
            l.ground = l.ground.scaled(0.8)
            l.groundAlt = l.groundAlt.scaled(0.8)
            l.precipitation = l.underwater ? "" : "rain"
            l.lightning = weather == "storm"
            l.stars = 0
            l.exposure *= 0.85
        case "snow":
            l.clouds = 0.9
            l.skyTop = l.skyTop.mixed(VColor(hex: "#9AA6B6"), 0.6)
            l.skyHorizon = l.skyHorizon.mixed(VColor(hex: "#DDE4EC"), 0.6)
            l.fog = l.fog.mixed(VColor(hex: "#E3E9F0"), 0.7)
            l.fogDensity = Swift.max(l.fogDensity, 0.3)
            l.ground = l.ground.mixed(VColor(hex: "#F4F7FA"), 0.75)
            l.groundAlt = l.groundAlt.mixed(VColor(hex: "#E2E9F0"), 0.7)
            l.foliage = l.foliage.mixed(VColor(hex: "#DDE7EE"), 0.35)
            l.sunIntensity *= 0.6
            l.precipitation = l.underwater ? "" : "snow"
            l.stars = 0
        case "fog":
            l.fogDensity = Swift.max(l.fogDensity, 0.75)
            l.fog = l.fog.mixed(VColor(hex: "#C9CFD6"), 0.5)
            l.skyHorizon = l.skyHorizon.mixed(l.fog, 0.7)
            l.sunIntensity *= 0.6
            l.stars *= 0.3
        default:
            break
        }
    }
}
