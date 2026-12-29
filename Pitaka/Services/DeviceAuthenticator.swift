import Foundation
import LocalAuthentication

enum AuthenticationOutcome: Equatable, Sendable {
    case success, cancelled
    /// The iPhone has no passcode, so there is nothing to check against.
    case noPasscode
    case failed(String)
}

/// Lets tests stand in for Face ID.
protocol Authenticating: Sendable {
    func authenticate(reason: String) async -> AuthenticationOutcome
}

/// Face ID or Touch ID, with the iPhone passcode as the system's own fallback.
struct DeviceAuthenticator: Authenticating {
    func authenticate(reason: String) async -> AuthenticationOutcome {
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .success : .cancelled
        } catch let error as LAError {
            switch error.code {
            case .passcodeNotSet: return .noPasscode
            case .userCancel, .appCancel, .systemCancel: return .cancelled
            default: return .failed(error.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static let fallback = Platform.isMac ? "password" : "passcode"

    /// "Face ID", "Touch ID", or the passcode or password when neither is set up.
    static var methodName: String {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return fallback }
        return switch context.biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        default: fallback
        }
    }
}
