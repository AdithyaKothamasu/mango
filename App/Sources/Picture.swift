import Foundation

/// A BenQ picture mode on VCP 0xDC, and which other controls it unlocks.
///
/// The table mirrors the EW-series schema shipped inside Display Pilot 2. The
/// monitor gates features per mode: a color temperature write in Cinema HDRi,
/// for instance, is acknowledged and then ignored. Each mode also keeps its own
/// color temperature and gamma, so switching modes changes what those read.
struct PictureMode: Identifiable, Equatable, Sendable {
    let name: String
    /// Value written to 0xDC.
    let code: UInt16
    /// Value the monitor reports back for HDRi modes, which differs from the
    /// one written: writing Cinema HDRi (0x43) reads back 0x1D.
    let readbackCode: UInt16?
    /// The firmware drives the backlight; 0x10 writes are stored but inert.
    let locksBrightness: Bool
    let lowBlueLight: Bool
    let brightnessIntelligence: Bool
    let aiContrast: Bool
    /// Color temperature presets this mode accepts.
    let colorTemperatures: [ColorTemperature]

    var id: UInt16 { code }

    func matches(_ value: UInt16) -> Bool {
        let low = value & 0xFF
        return low == code || low == readbackCode
    }

    static let standard = PictureMode(
        name: "Standard", code: 0x00, readbackCode: nil, locksBrightness: false,
        lowBlueLight: true, brightnessIntelligence: true, aiContrast: true,
        colorTemperatures: ColorTemperature.presets)

    static let all: [PictureMode] = [
        standard,
        PictureMode(name: "Game", code: 0x28, readbackCode: nil, locksBrightness: false,
                    lowBlueLight: true, brightnessIntelligence: true, aiContrast: true,
                    colorTemperatures: []),
        PictureMode(name: "M-book", code: 0x0F, readbackCode: nil, locksBrightness: false,
                    lowBlueLight: true, brightnessIntelligence: true, aiContrast: false,
                    colorTemperatures: [.user]),
        PictureMode(name: "User", code: 0x12, readbackCode: nil, locksBrightness: false,
                    lowBlueLight: true, brightnessIntelligence: true, aiContrast: true,
                    colorTemperatures: ColorTemperature.presets + [.user]),
        PictureMode(name: "sRGB", code: 0x0A, readbackCode: nil, locksBrightness: false,
                    lowBlueLight: false, brightnessIntelligence: false, aiContrast: false,
                    colorTemperatures: []),
        PictureMode(name: "Rec.709", code: 0x0C, readbackCode: nil, locksBrightness: false,
                    lowBlueLight: false, brightnessIntelligence: false, aiContrast: false,
                    colorTemperatures: []),
        PictureMode(name: "Cinema HDRi", code: 0x43, readbackCode: 0x1D, locksBrightness: true,
                    lowBlueLight: true, brightnessIntelligence: true, aiContrast: true,
                    colorTemperatures: []),
        PictureMode(name: "Game HDRi", code: 0x42, readbackCode: 0x1C, locksBrightness: true,
                    lowBlueLight: true, brightnessIntelligence: true, aiContrast: true,
                    colorTemperatures: []),
        PictureMode(name: "HDR", code: 0x41, readbackCode: 0x23, locksBrightness: true,
                    lowBlueLight: false, brightnessIntelligence: false, aiContrast: false,
                    colorTemperatures: []),
    ]

    /// The mode a raw 0xDC reading refers to, or nil for an unknown value.
    static func from(_ value: UInt16?) -> PictureMode? {
        guard let value else { return nil }
        return all.first { $0.matches(value) }
    }
}

/// Color temperature presets on VCP 0x14.
enum ColorTemperature: UInt16, CaseIterable, Identifiable, Sendable {
    case reddish = 0x04   // 5000K
    case normal  = 0x05   // 6500K
    case bluish  = 0x08   // 9300K
    case user    = 0x0B

    static let presets: [ColorTemperature] = [.reddish, .normal, .bluish]

    var id: UInt16 { rawValue }

    var name: String {
        switch self {
        case .reddish: "Warm"
        case .normal:  "Normal"
        case .bluish:  "Cool"
        case .user:    "User"
        }
    }
}
