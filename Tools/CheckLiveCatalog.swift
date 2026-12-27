import AppKit

// Explicit opt-in only. No title, UUID, or URL is printed. Exercise the
// real database read and the widget's action without navigating anywhere.
@main
struct CheckLiveCatalog {
    static func main() {
        guard let input = ProcessInfo.processInfo.environment["DOCKPING_CHECK_ID"],
              let uuid = UUID(uuidString: input) else {
            print("Set DOCKPING_CHECK_ID to the conversation UUID to check.")
            exit(2)
        }
        let id = uuid.uuidString.lowercased()
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        let widget = ChatSummary(frame: NSRect(x: 0, y: 0, width: 324, height: 78))
        guard let button = widget.subviews.compactMap({ $0 as? HitArea }).first else { exit(2) }
        let turns = LocalTurns()
        let catalog = ChatCatalog()
        let end = Date().addingTimeInterval(90)
        var last = ""
        var unused = false
        repeat {
            let now = Date().timeIntervalSince1970
            let sample = ChatSnapshot.sampled(local: turns.read(at: now, detectRequests: false,
                requestsAvailable: &unused, titles: false), catalog: catalog.read(at: now, titles: false),
                window: .init(state: .off), dismissed: [], sidebar: false, requests: false,
                controls: false, questionsAvailable: false, privateTitles: true)
            let found = sample.rows.filter { $0.source == .catalog && $0.id == id }
            let status = !sample.catalogAvailable ? "Catalog unavailable" :
                found.first?.status ?? "Conversation outside the activity list"
            if status != last { print(status); fflush(stdout); last = status }
            if found.count == 1, let row = found.first, row.phase == .thinking, sample.direct == row {
                widget.snapshot = sample
                var matched = false
                widget.onOpen = { target in
                    matched = target?.destination?.absoluteString == "https://chatgpt.com/c/" + id
                }
                if button.name == "ChatGPT, Thinking. Open this chat",
                   button.accessibilityPerformPress(), matched {
                    print("Verified the running conversation and its widget target.")
                    return
                }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        } while Date() < end
        print("No verified active headline for the requested conversation.")
        exit(1)
    }
}
