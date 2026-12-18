import Foundation
import SubScribeCore

@MainActor
final class PollScheduler: ObservableObject {
    private let store: UsageStore
    private var task: Task<Void, Never>?
    private let tickSeconds: TimeInterval = 15

    init(store: UsageStore) {
        self.store = store
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                let interval = self?.tickSeconds ?? 15
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    private func tick() async {
        let now = Date()
        for provider in store.providers {
            if let blocked = store.blockedUntil(provider.id), now < blocked { continue }
            let overdue = provider.lastChecked.map { now.timeIntervalSince($0) >= store.pollInterval } ?? true
            // A window whose Reset Time has passed means the ring is lying — refresh
            // out-of-band (floored to one per minute to avoid spamming during the gap).
            let windowRolled = provider.windows.contains { window in
                guard let resetsAt = window.resetsAt, resetsAt <= now else { return false }
                return provider.lastChecked.map { now.timeIntervalSince($0) >= 60 } ?? true
            }
            if overdue || windowRolled {
                await store.refresh(id: provider.id)
            }
        }
    }
}
