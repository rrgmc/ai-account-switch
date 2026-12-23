import Observation

/// The steps of the first-run setup. Each can be skipped and done later in the settings.
@MainActor @Observable
public final class SetupModel {
    public enum Step: Int, CaseIterable, Sendable {
        case accounts, startAtLogin, control, links
    }

    public private(set) var step: Step
    @ObservationIgnored private let onFinish: () -> Void

    public init(step: Step = .accounts, onFinish: @escaping () -> Void) {
        self.step = step
        self.onFinish = onFinish
    }

    public var isLast: Bool { step == Step.allCases.last }

    /// For "Continue" and for "Skip". Skipping changes nothing.
    public func next() {
        guard let following = Step(rawValue: step.rawValue + 1) else { return onFinish() }
        step = following
    }

    public func back() {
        if let previous = Step(rawValue: step.rawValue - 1) { step = previous }
    }

    /// A link that starts our app gets its chooser, and the setup waits for the next start.
    public static func isNeeded(isSetUp: Bool, startedByLink: Bool) -> Bool { !isSetUp && !startedByLink }
}
