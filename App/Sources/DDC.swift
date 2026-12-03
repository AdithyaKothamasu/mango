import Foundation
import IOKit
import CoreGraphics

// MARK: - DDC/CI over IOAVService (Apple Silicon)
// Verified against BenQ EW2790U on macOS 26.5 / M3 Pro.

typealias IOAVServiceRef = CFTypeRef

private let coreDisplay = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_NOW)

private typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
private typealias RWFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

// Private SPI: resolve optionally so a future macOS that drops these symbols
// disables DDC instead of calling through a null pointer.
private let avCreate = dlsym(coreDisplay, "IOAVServiceCreateWithService")
    .map { unsafeBitCast($0, to: CreateFn.self) }
private let avWrite  = dlsym(coreDisplay, "IOAVServiceWriteI2C")
    .map { unsafeBitCast($0, to: RWFn.self) }
private let avRead   = dlsym(coreDisplay, "IOAVServiceReadI2C")
    .map { unsafeBitCast($0, to: RWFn.self) }

/// VCP feature codes: the MCCS standard set plus BenQ's vendor registers,
/// recovered from Display Pilot 2's EW-series package and verified on an
/// EW2790U.
enum VCP: UInt8 {
    case luminance   = 0x10
    case contrast    = 0x12
    /// 4 = 5000K, 5 = 6500K, 8 = 9300K, 0x0B = user. Only writable in picture
    /// modes that allow color temperature; other modes ignore the write.
    case colorTemperature = 0x14
    case inputSource = 0x60
    case volume      = 0x62
    case gamma       = 0x72
    case mute        = 0x8D
    case powerMode   = 0xD6

    // BenQ vendor registers.
    /// Low Blue Light strength, 0 (off) through the reported maximum.
    case lowBlueLight = 0x19
    /// Brightness Intelligence: 0 off, non-zero is the B.I. mode.
    case brightnessIntelligence = 0x81
    case aiContrast  = 0xF3
    /// Picture mode. Some values (HDR/cinema) drive the backlight in firmware.
    case pictureMode = 0xDC

    /// How long the monitor needs after a write before it answers reliably.
    /// Display Pilot waits 500ms after a picture mode change, which also
    /// swaps in that mode's own color temperature and gamma.
    var settleDelay: useconds_t {
        self == .pictureMode ? 500_000 : 12_000
    }
}

/// I2C chip addresses a monitor's DDC/CI endpoint can answer on.
enum DDCAddress: UInt32, Sendable {
    case displayPort = 0x37
    case hdmiBridge  = 0xB7

    var label: String {
        switch self {
        case .displayPort: "USB-C / DisplayPort (0x37)"
        case .hdmiBridge:  "HDMI bridge (0xB7)"
        }
    }
}

/// DDC transport for one external display.
///
/// The I2C bus is slow (~75ms/write, ~100ms/read) and tolerates no concurrency,
/// so all traffic runs on one background queue and never blocks the caller.
/// Values are cached and written through, letting the UI stay at display rate
/// while the monitor catches up.
final class ExternalDisplay: @unchecked Sendable {
    /// Replaced whenever the display reconnects: sleep, unplug, or a mode
    /// change tears the old service down and the OS builds a new one. A stale
    /// handle still returns KERN_SUCCESS while doing nothing, so failures are
    /// silent and must be detected by reads coming back malformed.
    private var service: IOAVServiceRef
    /// I2C chip address of the monitor's DDC/CI endpoint. DisplayPort and
    /// USB-C answer on 0x37. A Mac's built-in HDMI port sits behind a Kinetic
    /// MCDP29xx DisplayPort-to-HDMI bridge that forwards DDC on 0xB7 instead
    /// (Display Pilot 2 makes the same switch for "bridged HDMI ports"), so
    /// reads that fail on one address are retried on the other.
    private var chip: UInt32 = DDCAddress.displayPort.rawValue
    private let addr: UInt32 = 0x51

    private let bus = DispatchQueue(label: "ddc.bus", qos: .userInitiated)

    /// Last value written or read per feature, so the UI never waits on I2C.
    private var cache: [VCP: (current: UInt16, max: UInt16)] = [:]
    private let cacheLock = NSLock()

    /// Newest pending value per feature; a drag overwrites rather than queues.
    private var pending: [VCP: UInt16] = [:]
    private let pendingLock = NSLock()

    /// Finds the external display's AV service, or nil if none is attached.
    private static func acquireService() -> IOAVServiceRef? {
        guard let avCreate else { return nil }
        var iter = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                IOServiceMatching("DCPAVServiceProxy"), &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }

        var found: IOAVServiceRef? = nil
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            let location = IORegistryEntrySearchCFProperty(
                svc, kIOServicePlane, "Location" as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? String
            if location == "External", found == nil {
                found = avCreate(kCFAllocatorDefault, svc)?.takeRetainedValue()
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        return found
    }

    init?() {
        guard let f = Self.acquireService() else { return nil }
        service = f
    }

    /// Rebinds to the current AV service. Called from the bus queue only.
    /// Returns false when no external display is attached.
    @discardableResult
    private func reconnect() -> Bool {
        guard let fresh = Self.acquireService() else { return false }
        service = fresh
        return true
    }

    /// Drops cached values so the next refresh re-reads real hardware state.
    func invalidate() {
        bus.async { [weak self] in
            guard let self else { return }
            _ = self.reconnect()
            self.cacheLock.lock(); self.cache.removeAll(); self.cacheLock.unlock()
        }
    }

    /// The address the monitor last answered on, for diagnostics.
    var address: DDCAddress {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return DDCAddress(rawValue: chip) ?? .displayPort
    }

    private func setChip(_ value: UInt32) {
        cacheLock.lock(); chip = value; cacheLock.unlock()
    }

    // MARK: Cache

    func cached(_ code: VCP) -> (current: UInt16, max: UInt16)? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cache[code]
    }

    private func store(_ code: VCP, current: UInt16, max: UInt16) {
        cacheLock.lock(); cache[code] = (current, max); cacheLock.unlock()
    }

    private func updateCachedCurrent(_ code: VCP, _ value: UInt16) {
        cacheLock.lock()
        if let existing = cache[code] { cache[code] = (value, existing.max) }
        cacheLock.unlock()
    }

    // MARK: Blocking primitives (bus queue only)

    private func readSync(_ code: VCP) -> (current: UInt16, max: UInt16)? {
        if let value = readOnce(code) { return value }

        // No answer: the monitor may sit behind an HDMI bridge on the other
        // address. Keep whichever address responds.
        let original = chip
        setChip(original == DDCAddress.displayPort.rawValue
                ? DDCAddress.hdmiBridge.rawValue : DDCAddress.displayPort.rawValue)
        if let value = readOnce(code) { return value }
        setChip(original)

        // Every attempt failed: after a display sleep or reconnect the handle
        // points at a service that no longer exists. Rebind and try again.
        guard reconnect() else { return nil }
        return readOnce(code)
    }

    private func readOnce(_ code: VCP) -> (current: UInt16, max: UInt16)? {
        guard let avWrite, let avRead else { return nil }
        for attempt in 0..<3 {
            var packet = [UInt8](repeating: 0, count: 12)
            packet[0] = 0x82
            packet[1] = 0x01
            packet[2] = code.rawValue
            packet[3] = 0x6E ^ packet[0] ^ packet[1] ^ packet[2] ^ packet[3]

            usleep(attempt == 0 ? 12_000 : 30_000)
            guard avWrite(service, chip, addr, &packet, 4) == KERN_SUCCESS else { continue }

            var reply = [UInt8](repeating: 0, count: 12)
            usleep(attempt == 0 ? 25_000 : 50_000)
            guard avRead(service, chip, addr, &reply, 12) == KERN_SUCCESS,
                  reply[2] == 0x02, reply[3] == 0x00, reply[4] == code.rawValue
            else { continue }

            let maxValue = UInt16(reply[6]) << 8 | UInt16(reply[7])
            let current  = UInt16(reply[8]) << 8 | UInt16(reply[9])
            return (current, maxValue)
        }
        return nil
    }

    private func writeSync(_ code: VCP, _ value: UInt16) {
        writeOnce(code, value)

        // A stale handle reports success while doing nothing, so a dead service
        // is only detectable by reads failing. Probe, and on failure rebind and
        // resend — otherwise the slider moves while the monitor ignores it,
        // which is exactly what happens after the display sleeps.
        guard readOnce(code) == nil else { return }
        if reconnect() { writeOnce(code, value) }
    }

    private func writeOnce(_ code: VCP, _ value: UInt16) {
        guard let avWrite else { return }
        var packet = [UInt8](repeating: 0, count: 12)
        packet[0] = 0x84
        packet[1] = 0x03
        packet[2] = code.rawValue
        packet[3] = UInt8(value >> 8)
        packet[4] = UInt8(value & 0xFF)
        packet[5] = 0x6E ^ 0x51 ^ packet[0] ^ packet[1] ^ packet[2] ^ packet[3] ^ packet[4]
        _ = avWrite(service, chip, addr, &packet, 6)
        usleep(code.settleDelay) // let the panel latch before the next packet
    }

    // MARK: Async API

    /// Refreshes `codes` in the background, then delivers the cache on the main queue.
    func refresh(_ codes: [VCP], completion: @escaping @MainActor () -> Void = {}) {
        bus.async { [weak self] in
            guard let self else { return }
            for code in codes {
                if let value = self.readSync(code) {
                    self.store(code, current: value.current, max: value.max)
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
    }

    /// Queues a write, keeping only the newest value per feature.
    ///
    /// A drag emits values far faster than the bus drains; coalescing means the
    /// monitor tracks the finger instead of replaying a backlog.
    func set(_ code: VCP, _ value: UInt16) {
        updateCachedCurrent(code, value)

        pendingLock.lock()
        let alreadyQueued = pending[code] != nil
        pending[code] = value
        pendingLock.unlock()
        guard !alreadyQueued else { return }

        bus.async { [weak self] in
            guard let self else { return }
            self.pendingLock.lock()
            let target = self.pending.removeValue(forKey: code)
            self.pendingLock.unlock()
            guard let target else { return }
            self.writeSync(code, target)
        }
    }

    /// Fractional setter (0...1) using the cached maximum.
    func setFraction(_ code: VCP, _ fraction: Double) {
        guard let maxValue = cached(code)?.max, maxValue > 0 else { return }
        let clamped = max(0, min(1, fraction))
        set(code, UInt16(clamping: Int((clamped * Double(maxValue)).rounded())))
    }

    /// Blocking read for CLI use, where latency does not matter.
    ///
    /// Never call from the bus queue — including from a `refresh` completion
    /// that has hopped back onto it: libdispatch traps on a reentrant `sync`.
    func readBlocking(_ code: VCP) -> (current: UInt16, max: UInt16)? {
        bus.sync {
            let value = readSync(code)
            if let value { store(code, current: value.current, max: value.max) }
            return value
        }
    }

    /// Blocking write for CLI use.
    func writeBlocking(_ code: VCP, _ value: UInt16) {
        bus.sync { writeSync(code, value) }
        updateCachedCurrent(code, value)
    }
}
