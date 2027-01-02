import SwiftUI
import Combine

@MainActor
final class AppLock: ObservableObject {
    @Published private(set) var isUnlocked = false

    private let authenticate: (String) async -> Bool
    private let onUnlock: (() -> Void)?

    init(
        authenticate: @escaping (String) async -> Bool = BiometricAuth.authenticate,
        onUnlock: (() -> Void)? = nil
    ) {
        self.authenticate = authenticate
        self.onUnlock = onUnlock
    }

    func unlock() async {
        let unlocked = await authenticate("Unlock Hyperdash")
        if unlocked {
            onUnlock?()
        }
        isUnlocked = unlocked
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if phase == .background { isUnlocked = false }
    }
}
