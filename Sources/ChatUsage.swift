import AppKit

/// Account-wide Codex limits, independent of the currently displayed chat.
/// Store only numbers for the standard bucket and the latest activity summary.
struct ChatUsage: Equatable {
    struct Window: Decodable, Equatable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: TimeInterval?

        var used: Int { Int(min(100,max(0,usedPercent)).rounded()) }
        var remaining: Int { 100 - used }
        var name: String {
            guard let minutes = windowDurationMins, minutes > 0 else { return "Codex" }
            if minutes == 10080 { return "Weekly" }
            if minutes == 1440 { return "Daily" }
            if minutes % 1440 == 0 { return "\(minutes / 1440)-day" }
            if minutes % 60 == 0 { return "\(minutes / 60)-hour" }
            return "\(minutes)-minute"
        }
        var resetLabel: String? {
            guard let resetsAt else { return nil }
            return Date(timeIntervalSince1970:resetsAt).formatted(.dateTime.weekday().month().day().hour().minute())
        }
        var description: String {
            "\(name) limit, \(remaining)% left" + (resetLabel.map { ". Resets \($0)" } ?? "")
        }
        func active(at date: Date) -> Bool {
            resetsAt.map { $0 > date.timeIntervalSince1970 } ?? true
        }
    }

    struct Day: Decodable, Equatable {
        let startDate: String
        let tokens: Int64
        var label: String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withFullDate]
            guard let date = formatter.date(from:startDate) else { return "Latest" }
            var style = Date.FormatStyle.dateTime.month().day()
            style.timeZone = TimeZone(secondsFromGMT:0)!
            return date.formatted(style)
        }
    }

    var windows: [Window] = []
    var latest: Day?
    var lifetime: Int64?
    var streak: Int?
    var available: Bool { !windows.isEmpty || latest != nil || lifetime != nil || streak != nil }

    func limiting(at date: Date) -> Window? {
        windows.filter { $0.active(at:date) }.min { $0.remaining < $1.remaining }
    }

    private struct Bucket: Decodable {
        let limitId: String?
        let primary: Window?
        let secondary: Window?
    }
    private struct Limits: Decodable {
        struct ByID: Decodable { let codex: Bucket? }
        let rateLimitsByLimitId: ByID?
        let rateLimits: Bucket?
    }
    private struct Activity: Decodable {
        struct Summary: Decodable {
            let lifetimeTokens: Int64?
            let currentStreakDays: Int?
        }
        let summary: Summary?
        let dailyUsageBuckets: [Day]?
    }
    private struct Reply<T: Decodable>: Decodable { let result: T? }

    init() {}
    init(limits: Data?, activity: Data?) {
        let decoder = JSONDecoder()
        if let limits, let reply = try? decoder.decode(Reply<Limits>.self,from:limits).result,
           let bucket = reply.rateLimitsByLimitId?.codex ?? reply.rateLimits,
           bucket.limitId == nil || bucket.limitId == "codex" {
            windows = [bucket.primary,bucket.secondary].compactMap { $0 }
        }
        if let activity, let result = try? decoder.decode(Reply<Activity>.self,from:activity).result {
            latest = result.dailyUsageBuckets?.filter { $0.tokens >= 0 && $0.startDate.count == 10 }
                .max { $0.startDate < $1.startDate }
            if let n = result.summary?.lifetimeTokens, n >= 0 { lifetime = n }
            if let n = result.summary?.currentStreakDays, n >= 0 { streak = n }
        }
    }
}

/// Use the running ChatGPT app's own Codex client for read-only requests.
/// No login files, session logs, browser cookies or transcript access.
final class UsageRequest {
    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        if process.isRunning { process.terminate() }
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    static func executable(in app: URL) -> URL? {
        for path in ["Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex","Contents/Resources/codex"] {
            let cli = app.appendingPathComponent(path)
            if FileManager.default.isExecutableFile(atPath:cli.path) { return cli }
        }
        return nil
    }

    /// This runs on a utility queue. Finish as soon as both responses arrive,
    /// even if the server sends unrelated notifications in between.
    func read(using executable: URL) -> ChatUsage {
        let input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = ["app-server","--listen","stdio://"]
        process.currentDirectoryURL = URL(fileURLWithPath:"/")
        process.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin",
                               "HOME":FileManager.default.homeDirectoryForCurrentUser.path,
                               "LANG":"en_US.UTF-8"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard !isCancelled else { return ChatUsage() }
        do { try process.run() } catch { return ChatUsage() }
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        _ = fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)
        let timeout = DispatchWorkItem { [weak self] in self?.cancel() }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+12, execute:timeout)
        defer {
            try? writer.close()
            try? reader.close()
            process.waitUntilExit()
            timeout.cancel()
        }
        guard !isCancelled else { process.terminate(); return ChatUsage() }
        var limits: Data?, activity: Data?
        struct Message: Decodable { let id: Int? }
        do {
            let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1"
            let hello: [String:Any] = ["id":1,"method":"initialize",
                "params":["clientInfo":["name":"dockping","title":"DockPing","version":version]]]
            try writer.write(contentsOf:JSONSerialization.data(withJSONObject:hello) + Data([10]))
            var buffer = Data(), bytes = 0, initialized = false
            let decoder = JSONDecoder()
            // Read what is available now. FileHandle.read(upToCount:) may
            // wait for a full buffer while the server waits for our request.
            var bytesIn = [UInt8](repeating:0,count:32768)
            while !isCancelled && (limits == nil || activity == nil) {
                let count = Darwin.read(reader.fileDescriptor,&bytesIn,32768)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { break }
                bytes += count
                guard bytes <= 1_048_576 else { break }
                buffer.append(bytesIn,count:count)
                while let end = buffer.firstIndex(of:10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    guard let id = try? decoder.decode(Message.self,from:line).id else { continue }
                    switch id {
                    case 1 where !initialized:
                        initialized = true
                        let requests = """
                        {"method":"initialized","params":{}}
                        {"id":2,"method":"account/rateLimits/read"}
                        {"id":3,"method":"account/usage/read"}

                        """
                        try writer.write(contentsOf:Data(requests.utf8))
                    case 2 where initialized: limits = line
                    case 3 where initialized: activity = line
                    default: break
                    }
                }
            }
        } catch { /* A partial response is still useful. */ }
        return ChatUsage(limits:limits,activity:activity)
    }
}

/// Keep usage reads off the status and request paths. No periodic work
/// while hidden. A reveal can refresh an old reading, never more than one
/// request at a time. Disabling the feature drops every cached number.
final class ChatUsageMonitor {
    private var pid: pid_t?
    private var timer: Timer?
    private var request: UsageRequest?
    private var visible = false
    private var nextRead = Date.distantPast
    private(set) var lastRead: Date?
    private(set) var value = ChatUsage()
    private(set) var status = "ChatGPT is closed"
    var changed: ((ChatUsage.Window?) -> Void)?
    var busy: Bool { request != nil }

    deinit {
        timer?.invalidate()
        request?.cancel()
    }

    func follow(_ pid: pid_t?) {
        guard self.pid != pid else { return }
        timer?.invalidate()
        timer = nil
        self.pid = pid
        request?.cancel()
        request = nil
        lastRead = nil
        value = ChatUsage()
        status = "ChatGPT is closed"
        changed?(nil)
        if pid != nil { refresh() }
    }

    func visibilityChanged(_ shown: Bool) {
        visible = shown
        timer?.invalidate()
        timer = nil
        if shown { check() }
    }

    func check() {
        guard pid != nil, !busy else { return }
        let now = Date()
        changed?(value.limiting(at:now))
        if now >= nextRead { refresh() }
        else { schedule() }
    }

    private func schedule() {
        timer?.invalidate()
        guard visible && pid != nil && !busy else { return }
        let timer = Timer(fire:nextRead,interval:0,repeats:false) { [weak self] _ in self?.check() }
        timer.tolerance = 3
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
    }

    func refresh() {
        guard let pid, !busy else { return }
        timer?.invalidate()
        let app = NSRunningApplication(processIdentifier:pid)
        guard app?.bundleIdentifier == chatAppID, let url = app?.bundleURL,
              let client = UsageRequest.executable(in:url) else {
            finish(ChatUsage(),missingClient:true)
            return
        }
        let task = UsageRequest()
        request = task
        status = "Checking usage…"
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let result = task.read(using:client)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request === task else { return }
                self.request = nil
                self.finish(result,missingClient:false)
            }
        }
    }

    private func finish(_ result: ChatUsage, missingClient: Bool) {
        let now = Date()
        value = result
        value.windows.removeAll { !$0.active(at:now) }
        lastRead = value.available ? now : nil
        status = missingClient ? "Codex client unavailable" :
            value.available ? "Updated " + now.formatted(date:.omitted,time:.shortened) : "Usage unavailable"
        let interval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 900.0 : 300.0
        nextRead = now.addingTimeInterval(interval)
        for window in value.windows {
            if let reset = window.resetsAt {
                nextRead = min(nextRead,Date(timeIntervalSince1970:reset+1))
            }
        }
        changed?(value.limiting(at:now))
        schedule()
    }
}
