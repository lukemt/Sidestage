import Foundation
import ServiceManagement

/// Launch-at-login registration through `SMAppService.mainApp`.
enum LaunchAtLogin {
    @MainActor static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Registers or unregisters the app. Errors propagate; `requiresApproval` is reported as an error
    /// with a readable message because the toggle would otherwise silently stay off.
    @MainActor static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
            if SMAppService.mainApp.status == .requiresApproval {
                throw LaunchAtLoginError(message: LaunchAtLoginError.approvalMessage)
            }
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

private struct LaunchAtLoginError: LocalizedError {
    static let approvalMessage = "Approve Sidestage in System Settings > General > Login Items"
    let message: String
    var errorDescription: String? { message }
}
