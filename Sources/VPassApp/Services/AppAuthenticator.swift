import AppKit
import Foundation
import LocalAuthentication

@MainActor
final class AppAuthenticator: ObservableObject {
    static let shared = AppAuthenticator()

    static let autoLockMinutesDefaultsKey = "security.autoLockMinutes"
    static let autoLockMinutesDefault = 24 * 60

    @Published private(set) var isUnlocked = false
    @Published private(set) var isAuthenticating = false
    @Published var errorMessage: String?

    private var activityMonitor: Any?
    private var idleCheckTimer: Timer?
    private var lastActivityAt = Date()

    private init() {}

    // 0 means never auto-lock. Read from defaults on every idle check so a
    // changed setting applies immediately without re-arming anything.
    private var autoLockMinutes: Int {
        UserDefaults.standard.object(forKey: Self.autoLockMinutesDefaultsKey) as? Int
            ?? Self.autoLockMinutesDefault
    }

    func authenticate(reason: String = "Unlock VPass to access your credentials.") {
        guard !isUnlocked, !isAuthenticating else {
            return
        }

        isAuthenticating = true
        errorMessage = nil

        Task {
            do {
                try await evaluate(reason: reason)
                markAuthenticated()
            } catch {
                if !isCancellation(error) {
                    errorMessage = error.localizedDescription
                }
            }
            isAuthenticating = false
        }
    }

    /// Locks until the next Touch ID or password check. Only the Lock button
    /// and the idle timeout call this; closing the window does not lock.
    func lock() {
        isUnlocked = false
        isAuthenticating = false
        errorMessage = nil
        stopIdleMonitoring()
    }

    private func markAuthenticated() {
        isUnlocked = true
        errorMessage = nil
        startIdleMonitoring()
    }

    // MARK: - Idle auto-lock

    // "Idle" means no keyboard/mouse events reaching VPass — using another app
    // counts as idle here, which is what you want for an unlocked vault
    // sitting in the background.
    private func startIdleMonitoring() {
        lastActivityAt = Date()

        if activityMonitor == nil {
            activityMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved]
            ) { event in
                MainActor.assumeIsolated {
                    AppAuthenticator.shared.lastActivityAt = Date()
                }
                return event
            }
        }

        idleCheckTimer?.invalidate()
        let timer = Timer(timeInterval: 15, repeats: true) { _ in
            MainActor.assumeIsolated {
                AppAuthenticator.shared.lockIfIdle()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleCheckTimer = timer
    }

    private func stopIdleMonitoring() {
        if let activityMonitor {
            NSEvent.removeMonitor(activityMonitor)
            self.activityMonitor = nil
        }
        idleCheckTimer?.invalidate()
        idleCheckTimer = nil
    }

    private func lockIfIdle() {
        guard isUnlocked else {
            return
        }
        if Self.shouldAutoLock(afterMinutes: autoLockMinutes, lastActivityAt: lastActivityAt) {
            lock()
        }
    }

    nonisolated static func shouldAutoLock(afterMinutes minutes: Int, lastActivityAt: Date, now: Date = Date()) -> Bool {
        minutes > 0 && now.timeIntervalSince(lastActivityAt) >= TimeInterval(minutes) * 60
    }

    private nonisolated func evaluate(reason: String) async throws {
        let context = LAContext()
        var authError: NSError?

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            throw authError ?? AuthError.unavailable
        }

        try await withCheckedThrowingContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? AuthError.failed)
                }
            }
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        guard let laError = error as? LAError else {
            return false
        }
        return laError.code == .userCancel || laError.code == .systemCancel || laError.code == .appCancel
    }
}

private enum AuthError: LocalizedError {
    case unavailable
    case failed

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Device authentication is not available. Set up Touch ID or a Mac password and try again."
        case .failed:
            "VPass could not verify your identity."
        }
    }
}
