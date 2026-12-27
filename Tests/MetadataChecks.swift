import Foundation
import SQLite3

// Begin with two metadata tables to exercise fallback without item history.
// All later items are synthetic and scoped to this temporary directory.
func checkLocalTurns() throws {
    let id = UUID().uuidString.lowercased()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DockPing-tests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let reader = LocalTurns(directory: dir)
    require(reader.read(at: 20000) == nil, "Invented a local database")
    func create(_ file: String, _ script: String) {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        require(sqlite3_open(dir.appendingPathComponent(file).path, &db) == SQLITE_OK, "Fixture database creation")
        require(sqlite3_exec(db,script,nil,nil,nil) == SQLITE_OK, "Fixture data")
    }
    create("state_5.sqlite","""
        CREATE TABLE threads(id, name, updated_at INTEGER, archived, source, attached_thread_parent_id, originator);
        INSERT INTO threads VALUES ('\(id)','Mock title',19999,0,'vscode',NULL,'Codex Desktop');
        INSERT INTO threads VALUES ('33333333-3333-4333-8333-333333333333','Archived',19999,1,'vscode',NULL,'Codex Desktop');
        INSERT INTO threads VALUES ('44444444-4444-4444-8444-444444444444','Child',19999,0,'vscode','\(id)','Codex Desktop');
        INSERT INTO threads VALUES ('55555555-5555-4555-8555-555555555555','External',19999,0,'cli',NULL,'CLI');
        INSERT INTO threads VALUES ('not-a-guid','Invalid ID',19999,0,'vscode',NULL,'Codex Desktop');
        """)
    create("thread_history_1.sqlite","""
        CREATE TABLE thread_turns(thread_id,turn_id,rollout_ordinal,status,started_at,completed_at);
        INSERT INTO thread_turns VALUES ('\(id)','old',1,'completed',19900,19901);
        INSERT INTO thread_turns VALUES ('\(id)','new',2,'interrupted',19995,19998);
        INSERT INTO thread_turns VALUES ('33333333-3333-4333-8333-333333333333','hidden',1,'inProgress',19998,NULL);
        """)
    create("thread_history_1.sqlite","""
        INSERT INTO thread_turns VALUES ('44444444-4444-4444-8444-444444444444','child',1,'inProgress',19999,NULL);
        INSERT INTO thread_turns VALUES ('55555555-5555-4555-8555-555555555555','unrelated',1,'inProgress',19999,NULL);
        INSERT INTO thread_turns VALUES ('not-a-guid','broken',1,'inProgress',19999,NULL);
        """)
    var available = true
    let files = ["state_5.sqlite", "thread_history_1.sqlite"].map { dir.appendingPathComponent($0) }
    let originals = try files.map { try Data(contentsOf: $0) }
    let rows = reader.read(at: 20000, detectRequests: true, requestsAvailable: &available)
    require(!available, "Missing event history was reported as connected")
    require(rows?.count == 1 && rows?.first?.title == "Mock title" && rows?.first?.phase == .interrupted, "Latest metadata only")
    let observed = try files.map { try Data(contentsOf: $0) }
    require(originals == observed, "Reading status modified a database")
    func expect(_ expected: ChatPhase, _ description: String, enabled: Bool = true) {
        let output = reader.read(at: 20000, detectRequests: enabled, requestsAvailable: &available)
        require(output?.first?.phase == expected && available == enabled, description)
    }
    create("thread_history_1.sqlite","""
        CREATE TABLE thread_items(thread_id,turn_id,item_type,rollout_ordinal INTEGER,item_json,
                                  item_id TEXT GENERATED ALWAYS AS ('call_' || rollout_ordinal) VIRTUAL);
        INSERT INTO thread_turns VALUES ('\(id)','live',3,'inProgress',19999,NULL);
        INSERT INTO thread_items VALUES ('\(id)','old','agentMessage',1,'{"questions":[{}]}');
        INSERT INTO thread_items VALUES ('\(id)','live','agentMessage',2,'{"delivery":"async","questions":null}');
        INSERT INTO thread_items VALUES ('\(id)','live','agentMessage',3,'invalid');
        INSERT INTO thread_items VALUES ('\(id)','live','commandExecution',4,'{"status":"inProgress"}');
        INSERT INTO thread_items VALUES ('\(id)','live','agentMessage',5,'{"questions":[]}');
        """)
    create("state_5.sqlite", "UPDATE threads SET updated_at=17000")
    expect(.thinking, "Fresh turn ignored while thread timestamp lagged")
    create("state_5.sqlite", "UPDATE threads SET updated_at=19999")
    expect(.thinking, "Async status, old question, empty list, or running command misclassified")
    create("thread_history_1.sqlite","""
        INSERT INTO thread_items VALUES ('\(id)','live','agentMessage',6,'{"delivery":"async","questions":[{}]}');
        INSERT INTO thread_items VALUES ('\(id)','live','agentMessage',7,'{}');
        INSERT INTO thread_items VALUES ('other','other','userMessage',8,NULL);
        """)
    expect(.input, "Working in parallel or another thread hid a question")
    expect(.thinking, "Metadata reader ignored opt-out", enabled: false)
    create("thread_history_1.sqlite","INSERT INTO thread_items VALUES ('\(id)','live','userMessage',9,NULL)")
    expect(.input, "Unrelated user message cleared the badge")
    func reply(_ call: Int, _ ordinal: Int, kind: String = "request_user_input_async", turn: String = "live") {
        let token = String(decoding:try! JSONSerialization.data(withJSONObject:[kind,"call_\(call)",0]),as:UTF8.self)
        let data = try! JSONSerialization.data(withJSONObject:[["questionItemId":token,"answer":"fixture"]])
        let envelope = "<send_user_message_question_reply>\n\(String(decoding:data,as:UTF8.self))\n</send_user_message_question_reply>\n"
        let item = try! JSONSerialization.data(withJSONObject:["content":[["text":envelope]]])
        let json = String(decoding:item,as:UTF8.self)
        create("thread_history_1.sqlite","INSERT INTO thread_items VALUES ('\(id)','\(turn)','userMessage',\(ordinal),'\(json)')")
    }
    reply(6, 11, turn: "old")
    reply(6, 12, kind: "unrelated")
    reply(60, 13)
    expect(.input,"Mismatched request cleared a question")
    create("thread_history_1.sqlite","INSERT INTO thread_items VALUES ('\(id)','live','agentMessage',10,'{\"questions\":[{}]}')")
    let before = reader.read(at:20000, detectRequests:true, requestsAvailable:&available,titles:false)
    require(before?.first?.pendingIDs == ["call_6","call_10"], "Lost a pending request ID")
    reply(6, 14)
    expect(.input, "A second question was dropped")
    let redacted = reader.read(at: 20000, detectRequests: true, requestsAvailable: &available, titles: false)
    require(redacted?.first?.title == "Codex chat" && redacted?.first?.working == true && redacted?.first?.pendingIDs == ["call_10"], "Private mode or parallel work")
    reply(10, 15)
    expect(.thinking, "Matching replies did not clear the badge")
    create("thread_history_1.sqlite","INSERT INTO thread_items VALUES ('\(id)','live','agentMessage',16,'{\"questions\":[{}]}')")
    expect(.input, "New request missed")
    let late = reader.read(at: 25000, detectRequests:true, requestsAvailable:&available, titles:false)
    require(late?.first?.phase == .input, "Stale threshold hid an explicit pending question")
    require(reader.read(at:25000)?.isEmpty == true, "Stale status survived without question checks")
    require(reader.read(at:107000,detectRequests:true,requestsAvailable:&available)?.isEmpty == true,
            "Reader surfaced history older than one day")
    create("thread_history_1.sqlite","UPDATE thread_turns SET status='completed',completed_at=20000 WHERE turn_id='live'")
    expect(.done, "A finished turn retained an old request")
    // The reader stays alive between ticks. A writer still needs to be able
    // to commit immediately, and a replaced file must invalidate both queries.
    create("state_5.sqlite","BEGIN EXCLUSIVE; UPDATE threads SET name='Changed'; COMMIT;")
    create("thread_history_1.sqlite","BEGIN EXCLUSIVE; COMMIT;")
    let updated = reader.read(at: 20000, detectRequests: true, requestsAvailable: &available)
    require(updated?.first?.title == "Changed", "Prepared metadata read missed a committed edit")
    let hidden = reader.read(at: 20000, detectRequests: false, requestsAvailable: &available, titles: false)
    require(!available && hidden?.first?.title == "Codex chat", "Fresh privacy options reused the previous query")
    let history = dir.appendingPathComponent("thread_history_1.sqlite")
    try FileManager.default.moveItem(at:history, to:dir.appendingPathComponent("previous.sqlite"))
    create("thread_history_1.sqlite","""
        CREATE TABLE thread_turns(thread_id,turn_id,rollout_ordinal,status,started_at,completed_at);
        INSERT INTO thread_turns VALUES ('\(id)','replacement',1,'inProgress',20000,NULL);
        """)
    let replaced = reader.read(at: 20000, detectRequests: false, requestsAvailable: &available, titles: false)
    require(replaced?.first?.turn == "replacement", "Read from a retired history database")
    create("thread_history_1.sqlite", "DROP TABLE thread_turns; CREATE TABLE thread_turns(unrecognized);")
    require(reader.read(at:20000) == nil, "An incompatible schema looked like an empty history")
    try FileManager.default.removeItem(at:dir.appendingPathComponent("state_5.sqlite"))
    require(reader.read(at:20000) == nil, "Read from missing metadata")
    reader.disconnect()
}
