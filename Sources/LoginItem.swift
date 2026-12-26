import AppKit
import ServiceManagement

enum LoginItem {
  static var service: SMAppService { .mainApp }
  static var enabled: Bool { service.status == .enabled }
  static var needsApproval: Bool { service.status == .requiresApproval }

  static func toggle() {
    do {
      if enabled {
        try service.unregister()
        return
      }
      if !needsApproval { try service.register() }
      if needsApproval { SMAppService.openSystemSettingsLoginItems() }
    } catch {
      let alert = NSAlert(error: error)
      alert.informativeText +=
        "\nKeep DockPing in Applications and check Login Items in System Settings."
      alert.runModal()
    }
  }
}
