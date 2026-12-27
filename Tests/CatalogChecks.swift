import Foundation
import SQLite3

func checkChatCatalog() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let dir = base.appendingPathComponent("sqlite")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let reader = ChatCatalog(directory: base)
    let file = dir.appendingPathComponent("codex.db")
    let key = UUID().uuidString.lowercased()
    let unread = UUID().uuidString.lowercased()
    func read(_ titles: Bool = true) -> [ChatRow]? { reader.read(at: 100000, titles: titles) }
    require(read() == nil && !FileManager.default.fileExists(atPath: file.path), "Created missing catalog")
    var db: OpaquePointer?
    require(sqlite3_open(file.path, &db) == SQLITE_OK, "Test catalog")
    defer { sqlite3_close(db) }
    func write(_ sql: String) {
        require(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK, "Catalog fixture")
    }
    write("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE local_thread_catalog_hosts(host_id,host_kind);
        INSERT INTO local_thread_catalog_hosts VALUES('cloud','chatgpt'), ('other','local');
        CREATE TABLE local_thread_catalog(host_id,thread_id,display_title,source_updated_at,source_recency_at,
                                        source_kind,missing_candidate,chatgpt_async_status);
        INSERT INTO local_thread_catalog VALUES
        ('cloud','\(key)','My chat',99900,99900,'chatgpt',0,NULL),
        ('cloud','\(unread)','Unread',99700,99700,'chatgpt',0,4),
        ('cloud','\(UUID())','Too old',10000,10000,'chatgpt',0,3),
        ('cloud','\(UUID())','Outside clock tolerance',100500,100500,'chatgpt',0,3),
        ('cloud','\(UUID())','Missing',99999,99999,'chatgpt',1,3),
        ('cloud','\(UUID())','Other',99999,99999,'cli',0,3),
        ('other','\(UUID())','Local',99999,99999,'chatgpt',0,3),
        ('cloud','invalid','Broken',99999,99999,'chatgpt',0,3);
        """)
    // The desktop catalog can stay idle throughout a running turn.
    // Selection and a Stop control must belong to the very same window.
    func live(_ sample: ChatSidebar.Sample, local: [ChatRow] = [], controls: Bool = true,
              sidebar: Bool = true, hide: Bool = false) -> ChatSnapshot {
        ChatSnapshot.sampled(local: local, catalog: read(!hide), window: sample, dismissed: [],
            sidebar: sidebar, requests: false, controls: controls, questionsAvailable: false, privateTitles: hide)
    }
    let target = ChatLink(URL(string: "https://chatgpt.com/c/\(key)"))!
    let other = ChatLink(URL(string: "https://chatgpt.com/c/\(unread)"))!
    let empty = ChatSidebar.Sample(state: .connected, controlsAvailable: true)
    var window = empty
    window.observeWindow(.thinking, selection: [target])
    let running = live(window)
    require(running.direct?.destination == target.url && running.thinking == 1 && running.headline == "My chat" &&
            running.generationVisible, "Window-specific activity lost the selected chat")
    require(live(window, hide: true).headline == "ChatGPT" && live(window, hide: true).direct?.title == "ChatGPT",
            "Selected row exposed private title")
    require(live(window, controls: false).thinking == 0 && live(window, sidebar: false).direct == nil,
            "Ignored an activity consent toggle")
    require(live(empty).thinking == 0 && !live(empty).generationVisible, "Control survived next scan")
    var separated = empty
    separated.observeWindow(.thinking, selection: [])
    separated.observeWindow(nil, selection: [target])
    require(live(separated).direct == nil && live(separated).thinking == 1, "Borrowed a link from another window")
    for selection: [ChatLink?] in [[nil], [target, other], [target, nil]] {
        var ambiguous = empty
        ambiguous.observeWindow(.thinking, selection: selection)
        require(live(ambiguous).direct == nil, "Ambiguous sidebar selection created a link")
    }
    var simultaneous = window
    simultaneous.observeWindow(.thinking, selection: [other])
    require(live(simultaneous).thinking == 2, "Two distinct working windows collapsed")
    var request = window
    request.rows = [SidebarLabels.parse(labels: ["My chat", "Needs approval"], url: target.url)!]
    require(live(request).detail == "Needs approval" && live(request).attention == 1,
            "Generation masked a request")
    let idle = ChatRow(source: .local, id: key, title: "Local", phase: .done, timestamp: 90, turn: "past")
    require(live(window, local: [idle]).direct?.destination == idle.destination &&
            live(window, local: [idle]).thinking == 1, "Local link lost during active work")
    require(live(empty, local: [idle]).thinking == 0, "Local control persisted after clearing")
    let initial = read()!
    require(initial.count == 2 && initial.map(\.phase) == [.recent,.unread], "Recency mistaken for running")
    write("UPDATE local_thread_catalog SET chatgpt_async_status=3 WHERE thread_id='\(key)'")
    let rows = read()!
    require(rows.first?.phase == .thinking && rows.first?.title == "My chat", "Missed live catalog update")
    require(read(false)?.allSatisfy { $0.title == "ChatGPT" } == true, "Catalog title leak")
    func sample(_ local: [ChatRow]?, _ sidebar: [ChatRow] = [], prompts: Set<ChatPhase> = []) -> ChatSnapshot {
        ChatSnapshot.sampled(local: local, catalog: read(),
            window: .init(state:.connected,rows:sidebar,prompts:prompts,controlsAvailable:true),
            dismissed: [], sidebar: true, requests: false, controls: true,
            questionsAvailable: false, privateTitles: false)
    }
    let catalogOnly = sample(nil)
    require(catalogOnly.catalogAvailable && !catalogOnly.localAvailable &&
            catalogOnly.headline == "My chat" && catalogOnly.detail == "Thinking" &&
            catalogOnly.direct?.destination?.absoluteString == "https://chatgpt.com/c/\(key)",
            "Catalog required local history or lost its link")
    let linked = SidebarLabels.parse(labels:["My chat","Working"], url: rows.first?.destination)!
    require(sample([], [linked], prompts:[.thinking]).thinking == 1, "Duplicated catalog and visible work")
    let approval = SidebarLabels.parse(labels:["My chat","Needs approval"], url:rows.first?.destination)!
    require(sample([], [approval]).attention == 1, "Catalog suppressed a verified approval")
    let local = ChatRow(source:.local,id:key,title:"Local",phase:.input,timestamp:99800,turn:"t")
    require(sample([local]).direct == local, "Newer catalog spinner hid a local request")
    var old = local
    old.phase = .done
    require(sample([old]).thinking == 1, "Stale completion hid a catalog update")
    write("UPDATE local_thread_catalog SET source_updated_at=96000 WHERE thread_id='\(key)'")
    require(sample([]).thinking == 0, "Expired work persisted")
    write("UPDATE local_thread_catalog SET chatgpt_async_status=NULL, source_updated_at=100000 WHERE thread_id='\(key)'")
    require(sample([]).detail == "Recent" && sample([]).thinking == 0, "Spinner survived a cleared status")
    write("UPDATE local_thread_catalog SET chatgpt_async_status=99 WHERE thread_id='\(key)'")
    require(!sample([]).needsAttention && sample([]).thinking == 0, "Invented unknown status")
    write("""
        CREATE TABLE active_chat_turns(thread_id, observed_at_ms);
        UPDATE local_thread_catalog SET source_updated_at=100 WHERE thread_id='\(key)';
        INSERT INTO active_chat_turns VALUES ('\(key)',99997000), ('\(key)',99998000), ('invalid',99998000);
        """)
    require(sample([]).thinking == 1 && sample([]).direct?.timestamp == 99998, "Missed fresh launch on an old chat")
    write("UPDATE local_thread_catalog SET source_updated_at=99999 WHERE thread_id='\(key)'")
    require(sample([]).thinking == 0, "Old launch overrode a newer inactive status")
    write("UPDATE active_chat_turns SET observed_at_ms=96000000")
    require(sample([]).thinking == 0, "Expired launch revived work")
    write("DROP TABLE local_thread_catalog")
    require(read() == nil && sample([local]).direct == local, "Lost working local source on schema change")
}
