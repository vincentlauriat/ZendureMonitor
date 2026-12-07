import Foundation

/// Battery control (zenSDK `POST /properties/write`): the pure decision rules
/// behind "Adjust Limits". ⚠️ These commands drive the real battery; every rule
/// here is pinned by characterization tests (LimitControlTests).

/// One writable property, named by its zenSDK key.
public enum LimitProperty: String, Codable, CaseIterable, Sendable {
    /// Reserve (discharge floor), tenths of a percent.
    case minSoc
    /// Charge ceiling, tenths of a percent.
    case socSet
    /// Surplus feed-in: 1 allowed, 2 forbidden (0 = disabled, never sent).
    case gridReverse
    /// AC mode: 1 charge from the mains, 2 discharge to the home.
    case acMode
    /// Output limit, watts.
    case outputLimit
    /// AC charge limit, watts.
    case inputLimit

    /// Values the Adjust Limits controls can send. A restore outside this
    /// range is refused: it would send something the UI never sends.
    public func accepts(_ value: Int) -> Bool {
        switch self {
        case .minSoc: return (0...500).contains(value)
        case .socSet: return (700...1000).contains(value)
        case .gridReverse, .acMode: return value == 1 || value == 2
        case .outputLimit, .inputLimit: return (0...2400).contains(value)
        }
    }
}

/// Confirmation an Apply needs before anything is written.
public enum LimitConfirmation: Equatable, Sendable {
    case none
    /// Reserve above a target's current level: the firmware recharges FROM THE
    /// GRID at full power (≈ 2.4 kW per SolarFlow 2400 Pro).
    case reserveChargesFromGrid
    /// Enabling surplus feed-in (grid-operator agreement in France).
    case enableFeedIn
    /// A 0 W output or charge limit cuts that flow entirely.
    case zeroLimit
}

/// The firmware's protection recharge: a reserve strictly above the current
/// level, with an unknown level never counting.
public enum ReserveRule {
    public static func wouldChargeFromGrid(level: Double?, reserve: Double) -> Bool {
        guard let level else { return false }
        return level < reserve
    }
}

/// Current values of one device, in the device's own units (% for SOC bounds).
public struct LimitSnapshot: Equatable, Sendable {
    public var electricLevel: Double?
    public var socMin: Double?
    public var socMax: Double?
    public var gridReverse: Int?
    public var acMode: Int?
    public var outputLimit: Double?
    public var inputLimit: Double?

    public init(electricLevel: Double? = nil, socMin: Double? = nil, socMax: Double? = nil,
                gridReverse: Int? = nil, acMode: Int? = nil,
                outputLimit: Double? = nil, inputLimit: Double? = nil) {
        self.electricLevel = electricLevel
        self.socMin = socMin
        self.socMax = socMax
        self.gridReverse = gridReverse
        self.acMode = acMode
        self.outputLimit = outputLimit
        self.inputLimit = inputLimit
    }

    /// The current value of `property` in wire units, nil when unknown.
    public func wireValue(_ property: LimitProperty) -> Int? {
        switch property {
        case .minSoc: return socMin.map { Int(($0 * 10).rounded()) }
        case .socSet: return socMax.map { Int(($0 * 10).rounded()) }
        case .gridReverse: return gridReverse
        case .acMode: return acMode
        case .outputLimit: return outputLimit.map { Int($0.rounded()) }
        case .inputLimit: return inputLimit.map { Int($0.rounded()) }
        }
    }
}

/// One Apply: exactly one property and its wire value.
public struct LimitChange: Equatable, Codable, Sendable {
    public var property: LimitProperty
    public var value: Int

    public init(property: LimitProperty, value: Int) {
        self.property = property
        self.value = value
    }

    /// Slider values (%, W) to wire values, exactly as the 2.x Settings pane.
    public static func reserve(percent: Double) -> LimitChange { .init(property: .minSoc, value: Int(percent * 10)) }
    public static func chargeMax(percent: Double) -> LimitChange { .init(property: .socSet, value: Int(percent * 10)) }
    public static func feedIn(_ value: Int) -> LimitChange { .init(property: .gridReverse, value: value) }
    public static func acMode(_ value: Int) -> LimitChange { .init(property: .acMode, value: value) }
    public static func outputLimit(watts: Double) -> LimitChange { .init(property: .outputLimit, value: Int(watts)) }
    public static func inputLimit(watts: Double) -> LimitChange { .init(property: .inputLimit, value: Int(watts)) }

    /// Body of `properties` in the write request.
    public var payload: [String: Int] { [property.rawValue: value] }

    /// Confirmation for this change against the levels of the devices it targets.
    public func confirmation(targetLevels: [Double?]) -> LimitConfirmation {
        Self.confirmation(for: payload, targetLevels: targetLevels)
    }

    /// The 2.x rule, kept over a whole payload: reserve above a target's level
    /// first, then enabling feed-in, then a 0 W limit.
    public static func confirmation(for payload: [String: Int], targetLevels: [Double?]) -> LimitConfirmation {
        let zeroesSomething = payload.contains {
            ($0.key == LimitProperty.outputLimit.rawValue || $0.key == LimitProperty.inputLimit.rawValue) && $0.value == 0
        }
        let enablesFeedIn = payload[LimitProperty.gridReverse.rawValue] == 1
        let reserveAboveLevel = payload[LimitProperty.minSoc.rawValue].map { tenths in
            targetLevels.contains { ReserveRule.wouldChargeFromGrid(level: $0, reserve: Double(tenths) / 10) }
        } ?? false
        if reserveAboveLevel { return .reserveChargesFromGrid }
        if enablesFeedIn { return .enableFeedIn }
        if zeroesSomething { return .zeroLimit }
        return .none
    }
}

/// Devices a command goes to. Never the aggregate.
public enum LimitTarget {
    /// Tag of the "All devices" choice.
    public static let all = "*all*"

    /// One controllable device is always the target; with several, nothing
    /// until one (or All) is chosen.
    public static func resolve(controllable: [String], selection: String?) -> [String] {
        if controllable.count == 1 { return controllable }
        if selection == all { return controllable }
        return controllable.filter { $0 == selection }
    }

    /// Device whose current values seed the controls: the first target, or
    /// the first controllable device while nothing is chosen yet, so the
    /// sheet never shows the built-in defaults as if they were the state.
    public static func seedSource(controllable: [String], selection: String?) -> String? {
        resolve(controllable: controllable, selection: selection).first ?? controllable.first
    }
}

/// Slider positions seeded from a device's current values (clamped, rounded
/// to the slider steps), exactly as the 2.x Settings pane.
public struct LimitControlValues: Equatable, Sendable {
    public var acMode = 2
    public var outputLimit: Double = 800
    public var inputLimit: Double = 1200
    public var reserve: Double = 20
    public var chargeMax: Double = 100
    public var feedIn = 2

    public init() {}

    public mutating func seed(from s: LimitSnapshot) {
        if let mode = s.acMode, mode == 1 || mode == 2 { acMode = mode }
        if let output = s.outputLimit { outputLimit = min(max(output, 0), 2400) }
        if let input = s.inputLimit { inputLimit = min(max(input, 0), 2400) }
        if let socMin = s.socMin { reserve = min(max((socMin / 5).rounded() * 5, 0), 50) }
        if let socMax = s.socMax { chargeMax = min(max((socMax / 5).rounded() * 5, 70), 100) }
        if let reverse = s.gridReverse { feedIn = reverse == 1 ? 1 : 2 }
    }
}

/// Sequential writes: one device after the other, the first failure stops the
/// series and says where.
public enum LimitWriter {
    /// Buttons stay disabled this long after the answer (anti double-send).
    public static let resendGuard: Duration = .seconds(2)

    public struct Outcome {
        /// Devices written successfully, in order.
        public var done: Int
        public var total: Int
        /// Device that failed, and why.
        public var failure: (id: String, error: Error)?
        public var succeeded: Bool { failure == nil }
    }

    public static func run(ids: [String], write: (String) async throws -> Void) async -> Outcome {
        var done = 0
        for id in ids {
            do {
                try await write(id)
                done += 1
            } catch {
                return Outcome(done: done, total: ids.count, failure: (id, error))
            }
        }
        return Outcome(done: done, total: ids.count, failure: nil)
    }
}
