import ApplicationServices
import ServiceManagement
import SwiftUI

final class Options: ObservableObject {
  @Published var request = true
  @Published var demoExpanded = false
  @Published var login = LoginItem.enabled
  @Published var consent = LiveDockRow.permitted
  @Published var tab = 0
  static let key = "DockPingSettings"
  @Published var settings: Settings {
    didSet {
      if oldValue != settings {
        defaults.set(try? JSONEncoder().encode(settings), forKey: Self.key)
        if oldValue.dockGap != settings.dockGap || oldValue.widgetWidth != settings.widgetWidth {
          onLayoutChange?()
        } else { onChange?() }
      }
    }
  }
  @Published var notice = ""
  var onChange: (() -> Void)?
  var onLayoutChange: (() -> Void)?
  var onAccessChange: (() -> Void)?
  var measurement: (() -> String)?
  @Published var sizing = ""
  func refreshSizing(access: Bool = LiveDockRow.permitted) {
    if consent != access {
      consent = access
      onAccessChange?()
    }
    let current = measurement?() ?? ""
    if current != sizing { sizing = current }
  }
  func enableLiveResizing(openSettings: () -> Void) {
    settings.accessibility = true
    if !consent { openSettings() }
  }

  private let defaults: UserDefaults
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    settings =
      defaults.data(forKey: Self.key).flatMap {
        try? JSONDecoder().decode(Settings.self, from: $0)
      } ?? Settings()
  }
}

struct SampleWidget: NSViewRepresentable {
  let request: Bool
  func makeNSView(context: Context) -> NSView {
    let first = ChatRow(
      source: .local, id: "preview", title: "Build the landing page",
      phase: request ? .approval : .thinking, timestamp: 1, turn: "example")
    let other = ChatRow(
      source: .local, id: "other", title: "Run the tests", phase: .thinking, timestamp: 0,
      turn: "test")
    return DockPanel.demoView(
      snapshot: ChatSnapshot(rows: [first, other], localAvailable: true),
      usage: nil, frame: NSRect(x: 0, y: 0, width: 274, height: 66))
  }
  func updateNSView(_ view: NSView, context: Context) {}
}

/// Keep the hosting view at its intrinsic size before ordering this accessory
/// app's window. A visible Dock widget says nothing about Settings visibility.
@MainActor
final class PreferencesWindow {
  let panel: NSPanel
  let welcome: Bool

  init(model: Options, welcome: Bool) {
    self.welcome = welcome
    let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                        backing: .buffered, defer: false)
    self.panel = panel
    panel.title = welcome ? "Welcome to DockPing" : "DockPing Settings"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    let host = NSHostingView(rootView: Preferences(model: model, welcome: welcome) {
      [weak panel] in panel?.close()
    })
    host.safeAreaRegions = []
    panel.contentView = host
    panel.setContentSize(host.fittingSize)
    panel.center()
  }

  func present() {
    if panel.isMiniaturized { panel.deminiaturize(nil) }
    let pointer = NSEvent.mouseLocation
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
       !panel.isVisible || !screen.visibleFrame.intersects(panel.frame) {
      let bounds = screen.visibleFrame
      panel.setFrameOrigin(NSPoint(x: (bounds.midX - panel.frame.width/2).rounded(),
                                   y: (bounds.midY - panel.frame.height/2).rounded()))
    }
    NSApp.activate()
    panel.makeKeyAndOrderFront(nil)
    panel.orderFrontRegardless()
  }
}

struct Preferences: View {
  @ObservedObject var model: Options
  let welcome: Bool
  let complete: () -> Void
  private func dimension(_ label: String, _ value: Binding<Int>, _ limits: ClosedRange<Int>) -> some View {
    HStack {
      Text(label)
      Slider(value: Binding(get: { Double(value.wrappedValue) },
                            set: { value.wrappedValue = Int($0.rounded()) }),
             in: Double(limits.lowerBound)...Double(limits.upperBound), step: 1)
        .accessibilityLabel(label)
      TextField(label, value: value, format: .number)
        .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
        .textFieldStyle(.roundedBorder).frame(width: 53)
      Text("pt").foregroundStyle(.secondary)
    }
  }
  private var accessButton: some View {
    Button("Open Accessibility Settings…") { openAccessibility() }
  }
  var body: some View {
    VStack(spacing: welcome ? 12 : 16) {
      if welcome && model.settings.enabled {
        ResizeSetup(model: model, complete: complete)
      } else if welcome {
        VStack(spacing: 6) {
          Text("Meet DockPing").font(.system(size: 26, weight: .bold))
          Text("Know when your agents need you.").foregroundStyle(.secondary)
        }
        Button {
          model.request.toggle()
        } label: {
          VStack(spacing: 12) {
            SampleWidget(request: model.request).id(model.request).frame(width: 274, height: 66)
            Text(
              model.request
                ? "Click to open the sample request" : "Working again  ·  Try another alert"
            )
            .font(.callout).foregroundStyle(.white.opacity(0.85))
          }.frame(maxWidth: .infinity).padding(.vertical, 16)
            .background(
              LinearGradient(
                colors: [Color(rgb: 0x304f60), Color(rgb: 0x10222a)], startPoint: .topLeading,
                endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 19))
        }.buttonStyle(.plain)
        VStack(alignment: .leading, spacing: 12) {
          Label(
            "Click to open a chat and show the next. Option-click for the list.", systemImage: "cursorarrow.click")
          Label {
            Text("Look for the bird in your menu bar when the Dock hides.")
          } icon: {
            Image(nsImage: PingMark.menuImage(enabled: true, waiting: false))
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .leading, spacing: 6) {
          Toggle("Hide chat titles", isOn: $model.settings.hideTitles)
          Toggle("Detect structured questions", isOn: $model.settings.questions)
          Toggle("Check visible prompt buttons", isOn: $model.settings.controls)
          Toggle("Check visible sidebar activity and selection", isOn: $model.settings.sidebar)
          Text("DockPing checks activity and unanswered question IDs on this Mac. Button and sidebar checks need Accessibility access. You reply in ChatGPT.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
        HStack {
          Button("Later", action: complete)
          Spacer()
          Button("Start DockPing") {
            model.refreshSizing()
            model.settings.enabled = true
          }
          .keyboardShortcut(.defaultAction)
        }
      } else {
        HStack {
          Text("DockPing").font(.title2.bold())
          Spacer()
          Toggle("Monitor activity", isOn: $model.settings.enabled).toggleStyle(.switch)
        }
        Picker("", selection: $model.tab) {
          Text("Widget").tag(0)
          Text("Activity & privacy").tag(1)
        }.labelsHidden().pickerStyle(.segmented)
        Form {
          if model.tab == 0 {
            Section {
              Picker("Beside the bottom Dock", selection: $model.settings.left) {
                Text("Left").tag(true)
                Text("Right").tag(false)
              }
              dimension("Dock gap", $model.settings.dockGap, 3...108)
              dimension("Widget width", $model.settings.widgetWidth, 166...432)
              Toggle("Follow live Dock resizing", isOn: $model.settings.accessibility)
              if model.settings.accessibility && !model.consent {
                Text("Turn on DockPing in macOS Settings. If it’s already on after an update, remove DockPing with − and add the new app with +.")
                  .font(.callout).foregroundStyle(.secondary)
                accessButton
              } else if model.settings.accessibility {
                Text(model.sizing).font(.callout).foregroundStyle(.secondary)
              } else if !model.settings.accessibility {
                Text("Turn on for precise placement using Accessibility. Otherwise the Dock size is estimated.")
                  .font(.callout).foregroundStyle(.secondary)
              }
            }
            Section {
              Toggle("Only show when a chat needs me", isOn: $model.settings.quiet)
              Toggle("Bounce for new requests", isOn: $model.settings.bounce)
              Toggle(
                "Next request shortcut   " + RequestShortcut.label, isOn: $model.settings.shortcut)
              Toggle(
                "Launch at login",
                isOn: Binding(
                  get: { model.login },
                  set: { _ in
                    LoginItem.toggle()
                    model.login = LoginItem.enabled
                  }))
            }
            Section {
              Toggle("Show Codex usage", isOn: $model.settings.usage)
              Text(
                "Uses the desktop app’s signed-in Codex client to request account limits and token totals. The ring shows the lowest remaining allowance."
              ).font(.callout).foregroundStyle(.secondary)
            }
          } else {
            Section {
              Toggle("Hide chat titles", isOn: $model.settings.hideTitles)
              Toggle("Detect structured questions", isOn: $model.settings.questions)
              Text(
                "ChatGPT and Codex activity uses read-only metadata in ~/.codex. Question matching checks for unanswered IDs. Activity from other accounts in this Mac profile can appear."
              ).font(.callout).foregroundStyle(.secondary)
            }
            Section("Optional Accessibility checks") {
              Toggle("Check visible prompt buttons", isOn: $model.settings.controls)
              Toggle("Check visible sidebar activity and selection", isOn: $model.settings.sidebar)
              if (model.settings.controls || model.settings.sidebar) && !model.consent {
                accessButton
              }
            }
          }
        }.formStyle(.grouped).frame(height: 385)
        HStack {
          Text(model.notice).foregroundStyle(.secondary).font(.callout).lineLimit(2)
          Spacer()
          Button("Done", action: complete).keyboardShortcut(.defaultAction)
        }
      }
    }.padding(24).frame(width: 464)
      .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
        let title = welcome ? "Welcome to DockPing" : "DockPing Settings"
        if NSApp.windows.contains(where: { $0.isVisible && $0.title == title }) {
          model.refreshSizing()
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in
        model.refreshSizing()
        model.login = LoginItem.enabled
      }
  }
}

@MainActor
private func openAccessibility() {
  // Register this copy of DockPing so the user only has to flip its switch.
  if !LiveDockRow.permitted {
    let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
  }
  NSWorkspace.shared.open(URL(string:
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
}

private struct ResizeSetup: View {
  @ObservedObject var model: Options
  let complete: () -> Void
  private var requested: Bool { model.settings.accessibility }
  private var ready: Bool { requested && model.consent }
  private var live: Bool { ready && model.sizing == DockPanel.liveStatus }

  var body: some View {
    VStack(spacing: 18) {
      VStack(spacing: 6) {
        Text(live ? "Live resizing is on" : ready ? "You’re all set" : "Follow your Dock")
          .font(.system(size: 26, weight: .bold))
        Text("Keep the same gap as your Dock grows or shrinks.")
          .foregroundStyle(.secondary)
      }
      ResizePreview(expanded: $model.demoExpanded)
      VStack(alignment: .leading, spacing: 10) {
        if ready {
          Label(live ? DockPanel.liveStatus : "Accessibility enabled", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green).font(.headline)
          Text(live
            ? "Try dragging the Dock divider. DockPing will move with it."
            : "DockPing will follow your bottom Dock when the widget is visible. Open ChatGPT to try it.")
          Text("Adjust the gap and width anytime from the bird menu under Settings → Widget.")
            .foregroundStyle(.secondary)
        } else if requested {
          Label("Waiting for macOS access", systemImage: "switch.2").font(.headline)
          Text("Turn on **DockPing** in System Settings and approve the macOS prompt. This screen updates automatically.")
          Text("Missing or already on? Use − to remove the old entry if needed, then + to add DockPing from Applications.")
            .font(.callout).foregroundStyle(.secondary)
        } else {
          Label("Live resizing is optional", systemImage: "arrow.left.and.right").font(.headline)
          if model.consent {
            Text("Accessibility is already allowed. Turn on live resizing to measure the Dock directly.")
          } else {
            Text("Choose **Enable Live Resizing**, then turn on **DockPing** in System Settings. macOS requires Accessibility access to measure the Dock.")
          }
          Text(model.settings.controls || model.settings.sidebar
            ? "Button and sidebar checks use this permission. Local status works without it."
            : "If you skip this step, DockPing estimates the Dock size.")
            .font(.callout).foregroundStyle(.secondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
      Divider()
      HStack {
        if ready {
          Spacer()
          Button("Done", action: complete).keyboardShortcut(.defaultAction)
        } else {
          Button("Skip for Now") {
            model.settings.accessibility = false
            complete()
          }
          Spacer()
          Button(requested ? "Open System Settings…" : "Enable Live Resizing") {
            model.refreshSizing()
            model.enableLiveResizing { openAccessibility() }
          }.keyboardShortcut(.defaultAction)
        }
      }.controlSize(.large)
    }
  }
}

// Both surfaces share a size and move together, leaving a constant gap.
private struct ResizePreview: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Binding var expanded: Bool
  private var size: CGFloat { expanded && !reduceMotion ? 40 : 27 }

  var body: some View {
    HStack(spacing: 10) {
      HStack(spacing: size * 0.11) {
        ForEach(["folder.fill", "safari.fill", "terminal.fill", "note.text"], id: \.self) { icon in
          Image(systemName: icon).resizable().scaledToFit()
            .frame(width: size, height: size).foregroundStyle(.white)
        }
      }
      .padding(size * 0.22)
      .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.38))
      HStack(spacing: size * 0.17) {
        Image(nsImage: PingMark.menuImage(enabled: true, waiting: false))
          .resizable().scaledToFit().frame(width: size).foregroundStyle(.white)
        VStack(alignment: .leading, spacing: 5) {
          Capsule().fill(.white).frame(width: size * 1.35, height: 5)
          Capsule().fill(.white.opacity(0.6)).frame(width: size, height: 4)
        }
      }
      .padding(.horizontal, size * 0.32).frame(height: size * 1.44)
      .background(Color(rgb: 0x09262d), in: RoundedRectangle(cornerRadius: size * 0.38))
    }
    .frame(maxWidth: .infinity, minHeight: 124)
    .background(
      LinearGradient(colors: [Color(rgb: 0x42777b), Color(rgb: 0x10222a)],
                     startPoint: .topLeading, endPoint: .bottomTrailing),
      in: RoundedRectangle(cornerRadius: 19))
    .accessibilityHidden(true)
    .task {
      guard !reduceMotion else { return }
      for _ in 0..<2 {
        for value in [true, false] {
          do { try await Task.sleep(for: .milliseconds(1250)) } catch { return }
          withAnimation(.easeInOut(duration: 0.85)) { expanded = value }
        }
      }
    }
  }
}
