import AppKit

struct PublishedBuild: Decodable {
  let version: String
  let build: Int

  static func parse(_ data: Data) -> PublishedBuild? {
    guard data.count <= 1024, let release = try? JSONDecoder().decode(Self.self, from: data),
      release.build > 0, release.version.wholeMatch(of: #/[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}/#) != nil
    else { return nil }
    return release
  }
}

@MainActor
final class UpdateChecks {
  private let defaults = UserDefaults.standard
  private let endpoint = URL(string: "https://dockping.kirbybach.me/version.json")!
  private let home = URL(string: "https://dockping.kirbybach.me/")!
  private let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
  private let interval: TimeInterval = 86400
  private var timer: Timer?
  private var task: Task<Void, Never>?
  private var newer: PublishedBuild?
  var automatic: Bool { defaults.bool(forKey: "automaticUpdateChecks") }
  var checking: Bool { task != nil }
  var menuTitle: String {
    if checking { return "Checking for Updates…" }
    if let newer { return "DockPing \(newer.version) Available…" }
    return "Check for Updates…"
  }

  func toggle() {
    defaults.set(!automatic, forKey: "automaticUpdateChecks")
    if !automatic {
      task?.cancel()
      task = nil
      newer = nil
    }
    start()
  }

  func start() {
    timer?.invalidate()
    guard automatic else { return }
    let last = defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
    let remaining = interval + last.timeIntervalSinceNow
    if remaining <= 0 || remaining > interval {
      check(manual: false)
      return
    }
    timer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
      Task { @MainActor in self?.check(manual: false) }
    }
    timer?.tolerance = 300
  }

  func check(manual: Bool) {
    guard !checking, manual || automatic else { return }
    defaults.set(Date(), forKey: "lastUpdateCheck")
    start()
    task = Task {
      let config = URLSessionConfiguration.ephemeral
      config.httpShouldSetCookies = false
      config.timeoutIntervalForResource = 15
      let session = URLSession(configuration: config)
      defer { session.invalidateAndCancel() }
      let result = try? await session.data(from: endpoint)
      guard !Task.isCancelled else { return }
      task = nil
      guard let (data, response) = result, response.url == endpoint,
        (response as? HTTPURLResponse)?.statusCode == 200,
        let release = PublishedBuild.parse(data)
      else {
        if manual { prompt("Couldn’t check for updates", "Try again when you’re online.") }
        return
      }
      newer = release.build > build ? release : nil
      if let newer {
        if manual || defaults.integer(forKey: "lastOfferedBuild") != newer.build {
          defaults.set(newer.build, forKey: "lastOfferedBuild")
          prompt("DockPing \(newer.version) is available",
                 "Download the new version from DockPing’s website. Quit DockPing before replacing it.",
                 offer: true)
        }
      } else if manual {
        prompt("DockPing is up to date", "You’re running the latest build or a newer preview.")
      }
    }
  }

  private func prompt(_ title: String, _ detail: String, offer: Bool = false) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: offer ? "Open Download Page" : "OK")
    if offer { alert.addButton(withTitle: "Later") }
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn && offer { NSWorkspace.shared.open(home) }
  }
}
