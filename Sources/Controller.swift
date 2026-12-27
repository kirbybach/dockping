import AppKit
import ApplicationServices
import SwiftUI
import os

private final class MenuCommand: NSMenuItem {
  let handler: () -> Void
  init(_ title: String, handler: @escaping () -> Void) {
    self.handler = handler
    super.init(title: title, action: #selector(run), keyEquivalent: "")
    target = self
  }
  required init(coder: NSCoder) { fatalError() }
  @objc func run() { handler() }
}

extension NSMenu {
  @discardableResult
  fileprivate func command(
    _ title: String, check: Bool = false, icon: String? = nil,
    action: @escaping () -> Void
  ) -> NSMenuItem {
    let choice = MenuCommand(title, handler: action)
    choice.state = check ? .on : .off
    if let icon { choice.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
    addItem(choice)
    return choice
  }
  fileprivate func separate() { addItem(NSMenuItem.separator()) }
}

@MainActor
final class PingController: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let model = Options()
  private let chats = ChatMonitor()
  private let usage = ChatUsageMonitor()
  private let panel = DockPanel()
  private let workspace = NSWorkspace.shared
  private let shortcut = RequestShortcut()
  private var navigator = RequestNavigator()
  private var attention = ChatAttention()
  private var current = ChatSnapshot()
  private var status: NSStatusItem!
  private let idleMark = PingMark.menuImage(enabled: true, waiting: false)
  private let activeMark = PingMark.menuImage(enabled: true, waiting: true)
  private let pausedMark = PingMark.menuImage(enabled: false, waiting: false)
  private let updates = UpdateChecks()
  private var preferencesWindow: PreferencesWindow?
  private var pid: pid_t?
  private var visibility: Bool?
  private var visibilityTimer: Timer?
  private var options: Settings { model.settings }

  func applicationDidFinishLaunching(_ notification: Notification) {
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    menu.delegate = self
    status.menu = menu
    updates.start()
    panel.onOpen = { [weak self] row in self?.openDisplayedChat(row?.destination) }
    panel.onSettings = { [weak self] in self?.preferences() }
    panel.onList = { [weak self] in self?.showChats() }
    chats.changed = { [weak self] snapshot in self?.receive(snapshot) }
    usage.changed = { [weak self] _ in self?.render() }
    shortcut.onPress = { [weak self] in self?.nextRequest() }
    model.onChange = { [weak self] in self?.sync() }
    model.onLayoutChange = { [weak self] in self?.render() }
    model.onAccessChange = { [weak self] in self?.panel.refreshAccess() }
    model.measurement = { [weak self] in self?.panel.sizingStatus ?? "" }
    for name in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
      NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
    ] {
      workspace.notificationCenter.addObserver(
        self, selector: #selector(applicationChanged(_:)), name: name, object: nil)
    }
    sync()
    if UserDefaults.standard.data(forKey: Options.key) == nil { preferences(welcome: true) }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    // Coming back from System Settings should return to the setup step.
    let inSetup = preferencesWindow?.welcome == true && preferencesWindow?.panel.isVisible == true
    preferences(welcome: inSetup || UserDefaults.standard.data(forKey: Options.key) == nil)
    return true
  }

  func applicationWillTerminate(_ notification: Notification) {
    visibilityTimer?.invalidate()
    shortcut.setEnabled(false)
    panel.hide()
    usage.follow(nil)
    workspace.notificationCenter.removeObserver(self)
  }

  @objc private func applicationChanged(_ note: Notification) {
    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app.bundleIdentifier != chatAppID
    {
      return
    }
    DispatchQueue.main.async { [weak self] in self?.sync() }
  }

  private func sync() {
    let next =
      options.enabled
      ? NSRunningApplication.runningApplications(withBundleIdentifier: chatAppID)
        .first(where: { !$0.isTerminated })?.processIdentifier : nil
    if next != pid {
      pid = next
      attention = ChatAttention()
      navigator = RequestNavigator()
      current = ChatSnapshot()
    }
    let s = options
    chats.follow(
      pid, sidebar: s.sidebar, requests: s.questions, controls: s.controls,
      privateTitles: s.hideTitles)
    usage.follow(s.usage ? pid : nil)
    if !shortcut.setEnabled(pid != nil && s.shortcut) {
      model.notice = "Shortcut in use. Choose Next Request in the menu."
    } else {
      model.notice =
        !s.enabled
        ? "Monitoring paused"
        : pid == nil ? "Open ChatGPT to begin" : "Click for a chat · Option-click for the list"
    }
    visibilityTimer?.invalidate()
    visibility = nil
    render()
    if next != nil && (s.sidebar || s.controls || s.usage) {
      monitorVisibility()
      let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.monitorVisibility() }
      }
      timer.tolerance = 0.15
      visibilityTimer = timer
    }
  }

  private func monitorVisibility() {
    let shown = panel.isVisible
    guard visibility != shown else { return }
    visibility = shown
    chats.visibilityChanged(shown)
    usage.visibilityChanged(shown)
  }

  private func receive(_ snapshot: ChatSnapshot) {
    navigator.reconcile(snapshot)
    current = attention.presentation(snapshot)
    let alert = attention.observe(
      current, at: CACurrentMediaTime(), visible: panel.isVisible,
      reduced: workspace.accessibilityDisplayShouldReduceMotion)
    render(bounce: alert)
  }

  private func render(bounce: Bool = false) {
    if pid != nil {
      panel.update(
        snapshot: current, usage: options.usage ? usage.value : nil, settings: options,
        bounce: bounce)
    } else {
      panel.hide()
    }
    let button = status?.button
    button?.image = options.enabled ? (current.needsAttention ? activeMark : idleMark) : pausedMark
    button?.imagePosition = .imageLeading
    button?.title = current.attention > 0 ? " \(current.attention)" : current.uncertain ? " ?" : ""
    button?.toolTip = "DockPing · " + (pid == nil ? model.notice : current.detail)
  }

  private func preferences(welcome: Bool = false) {
    // Let both menu tracking loops finish before requesting key focus.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if self.preferencesWindow?.welcome != welcome {
        self.preferencesWindow?.panel.close()
        self.preferencesWindow = PreferencesWindow(model: self.model, welcome: welcome)
      }
      self.model.refreshSizing()
      self.preferencesWindow?.present()
    }
  }

  private func nextRequest() {
    if let row = navigator.next(in: chats.snapshot) {
      openDisplayedChat(row.destination)
    } else {
      NSSound.beep()
    }
  }
  private func openChat(_ row: ChatRow? = nil) {
    let current = row.flatMap { selected in
      chats.snapshot.rows.first { $0.identity == selected.identity }
    }
    openDisplayedChat(current?.destination)
  }

  private func openDisplayedChat(_ link: URL?) {
    guard let appURL = workspace.urlForApplication(withBundleIdentifier: chatAppID) else { return }
    guard let link else {
      NSWorkspace.shared.openApplication(at: appURL, configuration: .init())
      return
    }
    // Send the link directly to the installed ChatGPT app. Never send
    // it to a browser or an unrelated handler for the custom scheme.
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    workspace.open([link], withApplicationAt: appURL, configuration: config) { _, error in
      if error != nil {
        DispatchQueue.main.async {
          NSWorkspace.shared.openApplication(at: appURL, configuration: .init())
        }
      }
    }
  }

  private func showChats() {
    let popup = NSMenu()
    addChats(to: popup)
    popup.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }

  private func addChats(to popup: NSMenu) {
    let snapshot = chats.snapshot
    popup.minimumWidth = 280
    var previousSection = ""
    for row in snapshot.rows {
      let phase = row.phase
      let section =
        row.request
        ? "Needs you" : row.possible ? "Check ChatGPT" : row.running ? "In progress" : "Recent"
      if previousSection != section {
        if !previousSection.isEmpty { popup.separate() }
        popup.addItem(.sectionHeader(title: section))
        previousSection = section
      }
      let title = row.title.count > 42 ? String(row.title.prefix(41)) + "…" : row.title
      var subtitle = row.status + " · " + row.source.rawValue
      if row.source == .local || row.source == .catalog {
        let format = RelativeDateTimeFormatter()
        format.unitsStyle = .short
        subtitle +=
          " · "
          + format.localizedString(
            for: Date(timeIntervalSince1970: row.timestamp), relativeTo: Date())
      }
      let item = popup.command(title) { [weak self] in self?.openChat(row) }
      item.image = NSImage(systemSymbolName: phase.icon, accessibilityDescription: phase.badge)?
        .withSymbolConfiguration(.init(paletteColors: [phase.color]))
      if #available(macOS 14.4, *) {
        item.subtitle = subtitle
      } else {
        item.title = "\(title) · \(phase.badge)"
      }
      item.toolTip = row.title + "\n" + (row.destination == nil ? "Open ChatGPT" : "Open this chat")
    }
    if snapshot.rows.isEmpty || snapshot.limited {
      popup.addItem(.sectionHeader(title: snapshot.coverage))
    }
    popup.separate()
    if snapshot.rows.contains(where: { $0.phase.finished }) {
      popup.command("Clear finished", icon: "checkmark.circle") { [weak self] in
        self?.chats.clearFinished()
      }
    }
    popup.command("Open ChatGPT", icon: "arrow.up.right") { [weak self] in self?.openChat() }
  }

  func menuDidClose(_ menu: NSMenu) {
    // Discard labels from the transient menu as soon as its action completes.
    DispatchQueue.main.async { [weak menu] in menu?.removeAllItems() }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    if pid != nil {
      let snapshot = chats.snapshot
      if snapshot.needsAttention {
        let title = shortcut.registered ? "Next Request  " + RequestShortcut.label : "Next Request"
        menu.command(title, icon: "arrow.up.right") { [weak self] in self?.nextRequest() }
      }
      addChats(to: menu)
      if options.usage {
        usage.check()
        var reading = usage.value
        reading.windows.removeAll { !$0.active(at: Date()) }
        let details = NSMenu()
        details.addItem(ChatUsageCard(usage: reading, status: usage.status).menuItem())
        if !usage.busy {
          details.command("Refresh Usage", icon: "arrow.clockwise") { [weak self] in
            self?.usage.refresh()
          }
        }
        let name =
          reading.limiting(at: Date()).map { "Codex Usage · \($0.remaining)% left" }
          ?? "Codex Usage"
        menu.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = details
      }
      let diagnostics = NSMenu()
      diagnostics.addItem(
        .sectionHeader(
          title: snapshot.localAvailable ? "Local Codex connected" : "Local Codex unavailable"))
      diagnostics.addItem(
        .sectionHeader(
          title: snapshot.catalogAvailable ? "ChatGPT catalog connected" : "ChatGPT catalog unavailable"))
      if options.questions {
        diagnostics.addItem(
          .sectionHeader(
            title: snapshot.requestsAvailable ? "Questions active" : "Questions unavailable"))
      }
      if options.controls {
        diagnostics.addItem(
          .sectionHeader(
            title: snapshot.controlsAvailable ? "Prompt checks active" : "Prompt checks unavailable"
          ))
      }
      if options.sidebar {
        diagnostics.addItem(
          .sectionHeader(
            title: snapshot.sidebar == .connected ? "Sidebar connected" : "Sidebar unavailable"))
      }
      if let date = chats.sampledAt {
        diagnostics.addItem(
          .sectionHeader(title: "Last check " + date.formatted(date: .omitted, time: .standard)))
      }
      diagnostics.command("Refresh", icon: "arrow.clockwise") { [weak self] in self?.chats.refresh()
      }
      menu.addItem(withTitle: "Activity Sources", action: nil, keyEquivalent: "").submenu =
        diagnostics
    } else {
      menu.addItem(.sectionHeader(title: model.notice))
      if options.enabled { menu.command("Open ChatGPT") { [weak self] in self?.openChat() } }
    }
    menu.separate()
    menu.command(
      options.enabled ? "Pause Monitoring" : "Start DockPing",
      icon: options.enabled ? "pause" : "play"
    ) { [weak self] in self?.model.settings.enabled.toggle() }
    menu.command("Settings…", icon: "gearshape") { [weak self] in self?.preferences() }
      .keyEquivalent = ","
    menu.command(updates.menuTitle, icon: "arrow.triangle.2.circlepath") { [weak self] in
      self?.updates.check(manual: true)
    }.isEnabled = !updates.checking
    menu.command("Automatically Check for Updates", check: updates.automatic) { [weak self] in
      self?.updates.toggle()
    }
    menu.command("Quit DockPing") { NSApp.terminate(nil) }.keyEquivalent = "q"
  }
}
