import AppKit

// These checks never attach to the desktop client or open a real thread.
private var assertions = 0

func require(_ condition: @autoclosure () -> Bool, _ error: String,
             file: StaticString = #fileID, line: UInt = #line) {
    guard condition() else { fatalError(error, file: file, line: line) }
    assertions += 1
}

for (status, ended, age, phase) in [
    ("inProgress",false,8,ChatPhase.thinking), ("completed",true,50,.done),
    ("waitingOnApproval",false,1,.approval), ("waitingOnUserInput",false,1,.input),
    ("completed",false,1,.unknown), ("inProgress",false,7200,.unknown),
    ("failed",true,4,.failed), ("interrupted",true,4,.interrupted), ("idle",false,4,.unknown)
] {
    require(ChatPhase.local(status: status, completed: ended, age: Double(age)) == phase, "Incorrect turn status")
}
let id = "11111111-1111-4111-8111-111111111111"
func sampleRow(_ title: String, _ phase: ChatPhase, _ key: String, time: Double = 100) -> ChatRow {
    ChatRow(source: .local, id: key, title: title, phase: phase, timestamp: time, turn: "sample")
}
require(ChatRow.cleanTitle("  First\nSecond\n  ") == "First Second", "Multiline title in menu")
require(ChatRow.cleanTitle(String(repeating: "X", count: 500)).count == 160, "Unbounded title")
let coding = sampleRow("Build the app", .thinking, id)
let finished = sampleRow("Finished example", .done, "B")
let attention = SidebarLabels.parse(labels: ["Build the app", "Waiting on approval"], url: coding.destination)!
let anonymousApproval = SidebarLabels.parse(labels: ["Build the app", "Waiting on approval"])!
require(SidebarLabels.parse(labels:["Budget, approval required"]) == nil, "Title created an approval")
let collision = ChatSnapshot(rows: ChatSnapshot.merged(local:[coding],sidebar:[anonymousApproval],dismissed:[]))
require(collision.rows.count == 2 && collision.rows.first?.destination == nil && collision.attention == 0 &&
    collision.uncertain && collision.direct == nil, "Guessed a destination by name")
let older = sampleRow("Old error", .failed, "error", time: 1)
let fresh = sampleRow("Fresh", .done, "fresh", time: 100)
let history = ChatSnapshot.merged(local: [older, fresh, coding], sidebar:[], dismissed:[])
require(history.map(\.phase) == [.thinking, .done, .failed], "Stale error displaced active work")
require(ChatSnapshot(localAvailable:true,sidebar:.unavailable).detail == "Codex only", "Lost coverage hidden")
let question = SidebarLabels.parse(labels: ["Plan a weekend","Needs your input"], url: URL(string:"https://chatgpt.com/c/22222222-2222-4222-8222-222222222222"))!
let normal = SidebarLabels.parse(labels: ["Regular chat","Thinking…"])!
require(SidebarLabels.parse(labels:["Approval process for a new project"]) == nil, "Title misclassified as approval")
require(SidebarLabels.parse(labels:["Done"]) == nil, "A status alone cannot identify a chat")
require(SidebarLabels.parse(labels:["Idle chat","Idle"]) == nil, "Idle misclassified as done")
require(SidebarLabels.parse(labels:["More", "2h", "New item"],progress:true)?.phase == .thinking, "Progress indicator")
require(SidebarLabels.parse(labels:["Conversation", "Status check", "Unread"])?.phase == .unread, "Unread vs completion")
require(SidebarLabels.parse(labels:["Question", "Needs approval","Thinking"])?.phase == .approval, "Approval priority")
let mixed = ChatSnapshot.merged(local: [finished,coding], sidebar: [normal,question,attention], dismissed: [])
require(mixed.map(\.phase) == [.approval,.input,.thinking,.done], "Attention ordering or duplicate chat")
require(mixed.first?.destination?.absoluteString == "codex://threads/\(id)", "Lost verified deep link")
require(question.destination?.host == "chatgpt.com" && finished.destination == nil, "Link validation")
let withoutPrompt = ChatSnapshot.merged(local: [finished,coding], sidebar: [], dismissed: [finished.revision])
require(withoutPrompt == [coding], "Dismissed turn resurfaced or approval stuck")
// A running turn can ask an optional question without publishing a wait state.
// Check what the widget displays as real status labels appear and disappear.
for (suffix, phase) in [("", ChatPhase.thinking), (", Waiting on approval", .approval),
                        (", Needs your input", .input), (", Working", .thinking), ("", .thinking)] {
    let sidebar = [SidebarLabels.parse(labels: [coding.title, String(suffix.dropFirst(2))], url: coding.destination)].compactMap { $0 }
    let snapshot = ChatSnapshot(rows: ChatSnapshot.merged(local: [coding], sidebar: sidebar, dismissed: []))
    require(snapshot.rows.count == 1 && snapshot.rows.first?.destination == coding.destination, "Lost chat identity")
    require(snapshot.detail == phase.badge && snapshot.attention == (phase.needsYou ? 1 : 0), "Stale request badge")
}
var resolved = coding
resolved.phase = .done
let oldRequest = SidebarLabels.parse(labels: [coding.title, "Needs approval"], url: coding.destination)!
let resolvedSnapshot = ChatSnapshot(rows: ChatSnapshot.merged(local: [resolved], sidebar: [oldRequest], dismissed: []))
require(resolvedSnapshot.attention == 0 && resolvedSnapshot.rows == [resolved], "Stale approval on a finished turn")
// A cached completion may belong to an earlier turn in this same chat.
func activitySample(_ local: [ChatRow]?, _ sidebar: [ChatRow] = [], _ hints: Set<ChatPhase> = [],
                    state: SidebarState = .connected, controls: Bool = true) -> ChatSnapshot {
    ChatSnapshot.sampled(local: local, window: .init(state: state, rows: sidebar, prompts: hints, controlsAvailable: true),
        dismissed: [], sidebar: true, requests: true, controls: controls, questionsAvailable: local != nil, privateTitles: false)
}
func spinner(_ time: Double) -> ChatRow {
    ChatRow(source: .sidebar, id: id, title: "New title", phase: .thinking,
            timestamp: time, turn: "new", link: ChatLink(coding.destination))
}
for phase in [ChatPhase.done, .interrupted, .failed] {
    let past = sampleRow(coding.title, phase, id)
    let next = activitySample([past], [spinner(101)])
    require(next.rows.count == 1 && next.thinking == 1 && next.direct?.destination == coding.destination,
            "Earlier result hid a newer verified spinner")
    require(activitySample([past], [spinner(99)]).rows == [past], "Cached spinner hid a completion")
    require(activitySample([past], [spinner(100)]).rows == [past], "Ambiguous timestamps revived a result")
    require(activitySample([past]).rows == [past], "Missing spinner persisted")
}
for phase in [ChatPhase.input, .approval] {
    let pending = sampleRow(coding.title, phase, id)
    require(activitySample([pending], [spinner(101)]).rows == [pending], "Spinner hid a request")
    require(activitySample([pending], state: .unavailable).attention == 1, "Outage hid local request")
    let shown = activitySample([], [], [phase], state: .unavailable)
    require(shown.uncertain && shown.limited && shown.rows.count == 1, "Visible prompt lost during outage")
    for _ in 0..<3 {
        let cleared = activitySample([coding], state: .unavailable)
        require(!cleared.needsAttention && cleared.limited && cleared.detail == "Thinking", "Stuck check reply")
    }
}
require(!activitySample(nil, [], [], state: .noPermission).needsAttention, "Unavailable sources invented a prompt")
require(activitySample([resolved], [], [.thinking]).direct == nil, "Unlinked activity opened an old thread")
require(activitySample([resolved], [], [.thinking]).detail == "Thinking", "Visible generation missed")
require(activitySample([coding], [], [.thinking]).rows == [coding], "Double-counted visible work")
require(activitySample([], [], [.thinking], controls: false).rows.isEmpty, "Disabled controls still used")
for marker in ["Working for 1m 8s", "Thinking 15s", "InProgress", "Generating reply…"] {
    require(SidebarLabels.parse(labels: ["Test", marker])?.running == true, "Missed running label")
}
require(SidebarLabels.parse(labels: ["Thinking about work"]) == nil, "Ordinary title created activity")
let sameName = sampleRow(coding.title,.thinking,"another")
let ambiguous = ChatSnapshot.merged(local:[coding,sameName],sidebar:[anonymousApproval],dismissed:[])
let single = ChatSnapshot(rows: [.init(source:.local, id:id, title:"Private", phase:.input, timestamp:100, turn:"1",working:true)], privateTitles:true)
require(single.direct?.destination != nil && single.thinking == 1 && single.headline == "ChatGPT", "Single private request")
require(ambiguous.count == 3 && ambiguous.first?.destination == nil, "Inferred an ambiguous deep link")
let latest = (0..<10).map { sampleRow("Test \($0)", .done, "D\($0)", time: Double($0)) }
let recent = ChatSnapshot.merged(local: latest,sidebar: [],dismissed: [])
require(recent.count == 6 && recent.first == latest.last, "Recent list")
require(ChatSnapshot.merged(local:latest,sidebar:[],dismissed:Set(recent.map(\.revision))).isEmpty, "Clearing paged in older items")

let qControls = [PromptButton.Control(kind: .skip, frame: NSRect(x: 12,y: 16,width: 50,height: 22)),
                 PromptButton.Control(kind: .submit, frame: NSRect(x: 70,y: 16,width: 50,height: 22))]
let stop = PromptButton.Control(kind: PromptButton("Stop generating")!, frame: qControls[1].frame)
require(PromptButton.match([stop]) == .thinking && PromptButton("Stop recording") == nil &&
    PromptButton("Stop") == nil, "Ambiguous control detected as active")
require(PromptButton.match(qControls + [stop]) == .input, "Spinner masked a reply")
require(PromptButton.match(qControls) == .input, "Missed reply buttons")
require(PromptButton.match([qControls[1]]) == nil, "Ordinary composer flagged")
require(PromptButton.match([qControls[0], .init(kind: .submit,frame: qControls[1].frame.offsetBy(dx: 0,dy: 100))]) == nil,
        "Unrelated controls counted as a question")
var anotherGroup = qControls[1]
anotherGroup.group = 2
require(PromptButton.match([qControls[0],anotherGroup]) == nil, "Controls from different containers matched")
let anonymous = ChatSnapshot.including(prompts: [.approval,.input], in: [question,coding])
require(anonymous.count == 4 && ChatSnapshot(rows:anonymous).attention == 1 && ChatSnapshot(rows:anonymous).uncertain,
        "Prompt attributed to the wrong thread or counted twice")
require(ChatSnapshot.including(prompts: [], in: [coding]) == [coding], "An expired prompt survived")

let consent = [PromptButton.Control(kind: .approve, frame: qControls[0].frame),
               PromptButton.Control(kind: .reject, frame: qControls[1].frame)]
require(PromptButton.match(consent) == .approval, "Missed an approval button pair")
require(PromptButton.match(consent + qControls) == .approval, "Reply buttons masked a decision")
require(PromptButton.match([consent[0]]) == nil, "Lone approval button flagged")
require(PromptButton("Allow once") == .approve && PromptButton("Don't allow") == .reject,
        "Alternative approval labels")
require(PromptButton("Submit answer") == .submit && PromptButton("Skip all") == .skip,
        "Alternative question labels")
require(PromptButton("Review changes") == nil, "Unrelated action created a request")

func checkLinks() {
    let first = "22222222-2222-4222-8222-222222222222"
    let regular = SidebarLabels.parse(labels:["Test chat","Thinking"],url:URL(string:"https://chatgpt.com/c/\(first)?discard=yes#fragment"))!
    require(regular.destination?.absoluteString == "https://chatgpt.com/c/\(first)", "Unexpected sidebar destination")
    for url in ["https://chatgpt.com/c/wrong/\(first)","https://unrelated.example/c/\(first)",
                "codex://threads/new","codex://settings/\(first)","https://chatgpt.com:443/c/\(first)"] {
        require(ChatLink(URL(string:url)) == nil, "Unexpected deep link accepted")
    }
    let validated = ChatLink(URL(string:"codex://threads/\(first)?test=123#more"))
    require(validated?.url.absoluteString == "codex://threads/\(first)", "Untrusted parameters reached chat link")
    for url in ["http://chatgpt.com/c/\(first)", "https://example.org@chatgpt.com/c/\(first)",
                "https://chatgpt.com.example.org/c/\(first)", "file:///c/\(first)"] {
        require(ChatLink(URL(string:url)) == nil, "Malformed destination accepted")
    }
}
checkLinks()
require(ChatSnapshot().detail == "Status unavailable", "Missing metadata looked like completion")
require(ChatSnapshot(localAvailable: true, sidebar: .noPermission).detail == "Codex only",
        "Declining Accessibility disabled local status")
require(ChatSnapshot(localAvailable: true, limited: true).detail == "Limited visibility",
        "Partial data looked complete")
print("Status, sidebar labels, prompt controls and validated navigation passed")

private func checkPrivacyDefaults() {
    var settings = Settings()
    require(!settings.enabled && !settings.hideTitles && !settings.usage && !settings.shortcut &&
            settings.sidebar && settings.controls && !settings.accessibility && settings.questions,
            "New profiles should show titles and check prompts once monitoring and access are enabled")
    settings.controls = false
    settings.hideTitles = true
    settings.enabled = true
    settings.left = true
    settings.sidebar = false
    settings.questions = false
    settings.quiet = true
    let data = try! JSONEncoder().encode(settings)
    let restored = try! JSONDecoder().decode(Settings.self, from: data)
    require(restored == settings && restored.hideTitles && !restored.controls && !restored.usage,
            "Opting into one check changed another")
    require(restored.dockGap == 8 && restored.widgetWidth == 324, "Legacy geometry defaults")
    settings.dockGap = 44
    settings.widgetWidth = 166
    let savedLayout = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    require(savedLayout == settings && savedLayout.dockGap == 44 && savedLayout.widgetWidth == 166, "Lost custom spacing")
    settings.dockGap = -9
    settings.widgetWidth = 800
    require(settings.dockGap == 3 && settings.widgetWidth == 432, "Geometry bounds")
    settings.controls = true
    settings.hideTitles = false
    let visible = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    require(!visible.hideTitles && visible.controls, "Lost saved title or prompt settings")
    print("Visible titles by default and saved privacy choices passed")
}

checkPrivacyDefaults()
try checkLocalTurns()
try checkChatCatalog()
print("SQLite fixtures, privacy toggles and schema changes passed")
checkChatAttention()
checkOverlappingRequests()
checkPerformance()
print("Alert lifecycle, bounce, shortcuts and polling passed")
checkChatUsage()
print("Account limits, expiry and optional usage passed")
checkLayout()
let published = PublishedBuild.parse(Data(#"{"version":"0.1.4","build":5}"#.utf8))
require(published?.build == 5 && published?.version == "0.1.4", "Valid release")
for sample in [#"{"version":"0.1.4","build":-1}"#, #"{"version":"bad","build":10}"#, "{}", String(repeating:"a",count:1025)] {
    require(PublishedBuild.parse(Data(sample.utf8)) == nil,"Invalid release accepted")
}
#if NATIVE_CHECKS
runNativeChecks()
#endif
print("DockPing passed \(assertions) assertions")
