import Foundation
import Combine

@MainActor
final class TradeViewModel: ObservableObject {
    enum Stage: Equatable {
        case preparing
        case ready
        case submitting
        case success(TradeReceipt)
        case failed(String)
    }

    @Published private(set) var stage: Stage = .preparing
    @Published private(set) var plan: TradePlan?
    @Published private(set) var context: TradeContext
    /// True while a revised plan is being prepared. The previous plan stays on
    /// screen, but it no longer matches the inputs, so it can't be submitted.
    @Published private(set) var isRevising = false

    private let desk: TradeDesk
    private var revision: Task<Void, Never>?

    init(context: TradeContext, desk: TradeDesk) {
        self.context = context
        self.desk = desk
    }

    /// Only a plan prepared for exactly what is on screen can be sent: for a
    /// close, the plan's size must come from the share currently picked.
    var canSubmit: Bool {
        guard stage == .ready, !isRevising, let plan else { return false }
        if case .closePosition(_, let fraction) = context {
            return plan.close?.fraction == fraction
        }
        return true
    }

    func prepare() async {
        stage = .preparing
        do {
            plan = try await desk.prepare(context)
            stage = .ready
        } catch {
            stage = .failed(error.userMessage)
        }
    }

    /// Picks a new share of the position to close and re-prepares the plan
    /// without leaving the review. Submitting is blocked from this call until
    /// the matching plan lands; a newer pick cancels this one. The returned
    /// task lets tests await the revision.
    @discardableResult
    func selectCloseFraction(_ fraction: Double) -> Task<Void, Never>? {
        guard stage == .ready, case .closePosition(let position, let current) = context,
              current != fraction else { return nil }
        revision?.cancel()
        let next = TradeContext.closePosition(position, fraction: fraction)
        context = next
        isRevising = true
        let task = Task { await self.revise(next) }
        revision = task
        return task
    }

    private func revise(_ next: TradeContext) async {
        do {
            let revised = try await desk.prepare(next)
            guard !Task.isCancelled else { return }
            plan = revised
            isRevising = false
        } catch {
            guard !Task.isCancelled else { return }
            isRevising = false
            stage = .failed(error.userMessage)
        }
    }

    func execute() async {
        guard canSubmit, let plan else { return }
        stage = .submitting
        do {
            let receipt = try await desk.execute(plan, reason: context.title)
            stage = .success(receipt)
        } catch {
            stage = .failed(error.userMessage)
        }
    }
}
