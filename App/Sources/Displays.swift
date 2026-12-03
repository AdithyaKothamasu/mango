import Foundation
import AppKit
import CoreGraphics

/// Brightness for both panels, tracked independently.
///
/// Each display keeps its own value so either can be driven at any time,
/// whatever the cursor is doing. The external display may be absent, in which
/// case only the built-in half is live.
@MainActor
final class Displays: ObservableObject {
    @Published private(set) var builtInBrightness: Double = 1
    @Published private(set) var externalBrightness: Double = 1
    @Published private(set) var externalName = "External Display"
    @Published private(set) var externalAvailable = false

    /// Set when the monitor reports a picture mode that locks brightness.
    @Published private(set) var brightnessLocked = false

    /// True when the attached monitor is a BenQ. Picture controls use BenQ's
    /// vendor registers, which other makers assign to unrelated functions, so
    /// they are read and written only on a BenQ.
    @Published private(set) var externalIsBenQ = false

    /// EDID manufacturer ID of the external monitor, for diagnostics.
    @Published private(set) var externalVendorID: UInt32?

    // Picture controls, read from the monitor's own registers.
    @Published private(set) var pictureMode: PictureMode?
    @Published private(set) var colorTemperature: ColorTemperature?
    @Published private(set) var lowBlueLight = 0
    @Published private(set) var lowBlueLightMax = 0
    @Published private(set) var brightnessIntelligence = false
    @Published private(set) var aiContrast = false

    /// Last non-zero B.I. mode seen, so turning B.I. back on restores it.
    private var brightnessIntelligenceMode: UInt16 = 1

    /// EDID manufacturer ID for BenQ ("BNQ"), as CoreGraphics reports it.
    private static let benqVendor: UInt32 = 0x09D1

    /// Standard MCCS registers, meaningful on any DDC/CI monitor.
    private static let standardCodes: [VCP] = [.luminance, .volume, .mute]
    /// BenQ registers whose meaning changes with the picture mode.
    private static let pictureCodes: [VCP] = [
        .pictureMode, .luminance, .colorTemperature, .lowBlueLight,
        .brightnessIntelligence, .aiContrast,
    ]

    /// Registers read whenever the panel opens or the monitor reconnects.
    private var monitorCodes: [VCP] {
        externalIsBenQ ? Self.standardCodes + Self.pictureCodes : Self.standardCodes
    }
    /// Registers re-read when the panel opens.
    private var reloadCodes: [VCP] {
        externalIsBenQ ? Self.pictureCodes : [.luminance]
    }

    let external: ExternalDisplay?

    init() {
        external = ExternalDisplay()
        externalAvailable = external != nil
        externalName = Self.externalScreenName() ?? "External Display"
        externalVendorID = Self.externalVendor()
        externalIsBenQ = externalVendorID == Self.benqVendor
        external?.refresh(monitorCodes) { [weak self] in
            self?.refresh()
        }
        refresh()

        // Track hotplug so the UI disables itself when the monitor goes away.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screensChanged() }
            }

        // Waking from sleep tears down and rebuilds the display's AV service,
        // leaving the cached handle pointing at a service that silently
        // swallows writes. Rebind as soon as the machine or the screen wakes.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displayLinkRestored() }
            }
        }
    }

    /// Manufacturer ID of the first external display, from its EDID.
    private static func externalVendor() -> UInt32? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count))
            .first { CGDisplayIsBuiltin($0) == 0 }
            .map { CGDisplayVendorNumber($0) }
    }

    private static func externalScreenName() -> String? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                    as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(number) == 0
        }?.localizedName
    }

    /// True while a physical external screen is attached and answering DDC.
    private var externalScreenAttached: Bool {
        NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                    as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(number) == 0
        }
    }

    /// Rebinds the DDC connection and re-reads the monitor after a wake or
    /// reconnect. A short delay lets the link finish coming up first.
    private func displayLinkRestored() {
        external?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.screensChanged()
        }
    }

    private func screensChanged() {
        externalAvailable = external != nil && externalScreenAttached
        if let name = Self.externalScreenName() { externalName = name }
        externalVendorID = externalAvailable ? Self.externalVendor() : nil
        externalIsBenQ = externalAvailable && externalVendorID == Self.benqVendor
        guard externalAvailable else { refresh(); return }
        external?.refresh(monitorCodes) { [weak self] in
            self?.refresh()
        }
    }

    /// Reads from cache only — safe to call on every UI event.
    func refresh() {
        builtInBrightness = Double(BuiltinDisplay.brightness ?? 1)
        externalAvailable = external != nil && externalScreenAttached

        guard externalAvailable, let external else {
            brightnessLocked = false
            return
        }
        if let (current, maxValue) = external.cached(.luminance), maxValue > 0 {
            externalBrightness = Double(current) / Double(maxValue)
        }

        // 0xDC is a BenQ register here; another maker's value means nothing
        // to this table and must not be mistaken for a brightness lock.
        guard externalIsBenQ else {
            pictureMode = nil
            brightnessLocked = false
            return
        }

        let rawMode = external.cached(.pictureMode)?.current
        pictureMode = PictureMode.from(rawMode)
        // An unrecognised non-zero mode is most likely another HDR variant.
        brightnessLocked = pictureMode?.locksBrightness ?? (rawMode.map { $0 != 0 } ?? false)

        colorTemperature = external.cached(.colorTemperature)
            .flatMap { ColorTemperature(rawValue: $0.current) }
        if let (current, maxValue) = external.cached(.lowBlueLight) {
            lowBlueLight = Int(current)
            lowBlueLightMax = Int(maxValue)
        }
        if let bi = external.cached(.brightnessIntelligence)?.current {
            brightnessIntelligence = bi != 0
            if bi != 0 { brightnessIntelligenceMode = bi }
        }
        if let ai = external.cached(.aiContrast)?.current {
            aiContrast = ai != 0
        }
    }

    /// Pulls fresh values off the wire, then updates the UI.
    func reload(completion: @escaping @MainActor () -> Void = {}) {
        guard externalAvailable, let external else {
            refresh(); completion(); return
        }
        external.refresh(reloadCodes) { [weak self] in
            self?.refresh()
            completion()
        }
    }

    // MARK: Brightness test

    enum BrightnessTestResult: Equatable {
        /// No external monitor is attached.
        case noMonitor
        /// The monitor never answered a DDC/CI read: DDC/CI is off, or the
        /// cable, adapter or dock does not carry it.
        case noResponse
        /// Reads work but the new value did not stick.
        case notApplied
        /// The monitor took the new value; only the user can confirm the
        /// panel visibly changed.
        case applied(DDCAddress)
    }

    /// Dims the monitor noticeably, reads the value back, then restores it.
    ///
    /// The read-back proves the monitor accepted the write, but a monitor can
    /// accept a value and ignore it (some picture modes do), so the caller
    /// should still ask the user whether they saw the change.
    func testExternalBrightness(completion: @escaping @MainActor (BrightnessTestResult) -> Void) {
        screensChanged()
        guard externalAvailable, let external else { completion(.noMonitor); return }

        external.invalidate()
        external.refresh([.luminance]) { [weak self] in
            guard let self else { return }
            guard let (current, maxValue) = external.cached(.luminance), maxValue > 0 else {
                completion(.noResponse); return
            }
            let original = Double(current) / Double(maxValue)
            // A 40-point swing is hard to miss; go whichever way has room.
            let target = original > 0.45 ? original - 0.4 : original + 0.4
            let expected = UInt16((target * Double(maxValue)).rounded())

            self.setExternalBrightness(target)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                external.refresh([.luminance]) { [weak self] in
                    guard let self else { return }
                    let readBack = external.cached(.luminance)?.current
                    self.setExternalBrightness(original)
                    if let readBack, abs(Int(readBack) - Int(expected)) <= 2 {
                        completion(.applied(external.address))
                    } else {
                        completion(.notApplied)
                    }
                }
            }
        }
    }

    // MARK: Diagnostics

    /// Whether the monitor has answered a DDC read since it was connected.
    var ddcResponding: Bool {
        externalAvailable && external?.cached(.luminance) != nil
    }

    /// The I2C address the monitor answers DDC on.
    var ddcAddress: DDCAddress? {
        ddcResponding ? external?.address : nil
    }

    /// The three-letter PNP manufacturer code, e.g. "BNQ" for BenQ, "GSM" for LG.
    var externalManufacturer: String? {
        guard let id = externalVendorID, id != 0 else { return nil }
        let letters = [(id >> 10) & 0x1F, (id >> 5) & 0x1F, id & 0x1F]
        guard letters.allSatisfy({ (1...26).contains($0) }) else { return nil }
        return String(letters.map { Character(UnicodeScalar(UInt8($0) + 64)) })
    }

    // MARK: Built-in

    func setBuiltInBrightness(_ value: Double) {
        let clamped = max(0, min(1, value))
        builtInBrightness = clamped
        BuiltinDisplay.setBrightness(Float(clamped))
    }

    func adjustBuiltInBrightness(by delta: Double) {
        // Read back the real value first; the user may have changed it elsewhere.
        if let actual = BuiltinDisplay.brightness { builtInBrightness = Double(actual) }
        setBuiltInBrightness(builtInBrightness + delta)
    }

    // MARK: External

    func setExternalBrightness(_ value: Double) {
        guard externalAvailable else { return }
        let clamped = max(0, min(1, value))
        externalBrightness = clamped
        external?.setFraction(.luminance, clamped)
    }

    func adjustExternalBrightness(by delta: Double) {
        guard externalAvailable else { return }
        setExternalBrightness(externalBrightness + delta)
    }

    /// Switches the monitor to Standard picture mode, which unlocks brightness.
    func unlockBrightness(completion: @escaping @MainActor () -> Void = {}) {
        setPictureMode(.standard, completion: completion)
    }

    // MARK: Picture

    /// Changes picture mode, then re-reads everything the mode governs: the
    /// new mode brings its own color temperature, gamma and brightness lock.
    func setPictureMode(_ mode: PictureMode,
                        completion: @escaping @MainActor () -> Void = {}) {
        guard externalAvailable, externalIsBenQ, let external else { completion(); return }
        pictureMode = mode
        brightnessLocked = mode.locksBrightness
        external.set(.pictureMode, mode.code)
        // The bus is serial, so this read runs after the write has settled.
        external.refresh(Self.pictureCodes) { [weak self] in
            self?.refresh()
            completion()
        }
    }

    func setColorTemperature(_ value: ColorTemperature) {
        guard externalAvailable, externalIsBenQ, let external else { return }
        colorTemperature = value
        external.set(.colorTemperature, value.rawValue)
        confirm(.colorTemperature)
    }

    func setLowBlueLight(_ level: Int) {
        guard externalAvailable, externalIsBenQ, let external else { return }
        let clamped = max(0, min(lowBlueLightMax, level))
        lowBlueLight = clamped
        external.set(.lowBlueLight, UInt16(clamped))
        confirm(.lowBlueLight)
    }

    func setBrightnessIntelligence(_ on: Bool) {
        guard externalAvailable, externalIsBenQ, let external else { return }
        brightnessIntelligence = on
        external.set(.brightnessIntelligence, on ? brightnessIntelligenceMode : 0)
        // B.I. takes over the backlight, so the brightness reading moves too.
        confirm(.brightnessIntelligence, .luminance)
    }

    func setAIContrast(_ on: Bool) {
        guard externalAvailable, externalIsBenQ, let external else { return }
        aiContrast = on
        external.set(.aiContrast, on ? 1 : 0)
        confirm(.aiContrast)
    }

    /// Reads a register back after a write, so the UI shows what the monitor
    /// actually accepted rather than what was asked for. A write the current
    /// mode rejects snaps back here.
    private func confirm(_ codes: VCP...) {
        external?.refresh(codes) { [weak self] in self?.refresh() }
    }
}
