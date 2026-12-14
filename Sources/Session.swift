import SwiftUI
import AppKit

enum SessionPhase { case connecting, trust, challenge, ready, stopped }
enum WorkspaceMode: String, CaseIterable,Identifiable {
    case terminal = "终端", files = "文件", split = "分屏"
    var id:String {rawValue}
    var symbol: String {
        switch self {case .terminal:return "terminal";case .files:return "folder";case .split:return "rectangle.split.1x2"}
    }
}

final class Session: ObservableObject,Identifiable {
    let id = UUID()
    weak var app: AppState?
    @Published var profile: Profile
    let keep: Bool
    private let transport = Transport()
    private var credential = ""
    private var handlers:[String:(Message)->Void] = [:]
    private var tasks:[String:Transfer] = [:]
    private var shellCounter = 0
    @Published var phase = SessionPhase.connecting
    @Published var message = ""
    @Published var question = Message()
    @Published var hasFiles = false
    @Published var mode: WorkspaceMode = .terminal
    @Published var terminals: [TerminalModel] = []
    @Published var currentTerminal: String = ""
    @Published var showQueue = false
    @Published var showSearch = false
    @Published var searchTerm = ""
    @Published var focusedRemote = false
    @Published var conflict:Transfer?
    let local = DirectoryModel(remote:false)
    let remote = DirectoryModel(remote:true)
    var terminal: TerminalModel? { terminals.first {$0.id == currentTerminal} }
    var connected: Bool {phase == .ready}
    var canShell: Bool {profile.service == .ssh}
    var queue:[Transfer] {app?.transfers.filter {$0.sessionID == id} ?? []}
    var runningCount:Int {tasks.count}
    var pane:DirectoryModel {focusedRemote ? remote : local}
    init(app:AppState,profile:Profile,keep:Bool) {
        self.app = app
        self.profile = profile
        self.keep = keep
        local.session = self
        remote.session = self
        transport.onMessage = { [weak self] in self?.receive($0) }
        transport.onEnd = { [weak self] in
            if self?.phase != .stopped {self?.stop("连接已关闭，请重新连接。")}
        }
    }
    func start(_ secret:String) {
        if keep && profile.remember {credential = secret}
        let pin = app?.data.pins[profile.pinID]
        do {try transport.start(profile.loginPayload(secret:secret,pin:pin))}
        catch {stop(error.localizedDescription)}
    }
    func request(_ v:Message,callback:@escaping (Message)->Void) {
        guard connected else {callback(["event":"error","message":"连接已关闭。"]);return}
        var payload = v
        let id = v["id"] as? String ?? UUID().uuidString
        payload["id"] = id
        handlers[id] = callback
        transport.send(payload)
    }
    func answer(_ accept:Bool,value:String = "") {
        guard phase == .trust || phase == .challenge else{return}
        if accept && phase == .trust {
            let pin = question.str("fingerprint")
            if let known = app?.data.pins[profile.pinID],known != pin {stop("另一会话已记录不同的主机指纹，请核对后重连。");return}
            app?.data.pins[profile.pinID] = pin
            app?.persist()
        }
        if accept && question.str("kind") == "passphrase" && profile.remember && keep {credential = value}
        question = [:]
        phase = .connecting
        transport.send(["op":"answer","accept":accept,"data":value])
    }
    private func receive(_ v:Message) {
        let event = v.str("event")
        let id = v.str("id")
        switch event {
        case "trust","challenge":
            question = v
            phase = event == "trust" ? .trust : .challenge
            app?.objectWillChange.send()
        case "connected":
            hasFiles = v.flag("files")
            message = v.str("message")
            phase = .ready
            app?.finishLogin(self,secret:credential)
            credential = ""
            if canShell {
                let preferred = UserDefaults.standard.string(forKey:"startMode") ?? ""
                mode = hasFiles ? (WorkspaceMode(rawValue:preferred) ?? .split) : .terminal
                newTerminal(switchMode:false)
            } else {mode = .files}
            if hasFiles {
                remote.home = v.str("home")
                remote.path = remote.home
                remote.go(profile.remoteDir.isEmpty ? remote.home : profile.remoteDir)
                local.path = NSHomeDirectory()
                local.go(profile.localDir.isEmpty ? NSHomeDirectory() : profile.localDir.expanded)
            }
            if !message.isEmpty {app?.notify(message)}
            focusIfNeeded()
        case "output","terminalOpen","terminalExit":
            let t = terminals.first {$0.id == id}
            if event == "output" {t?.write(v.str("data"))}
            else if event == "terminalOpen" {t?.begin()}
            else {t?.finish(v.str("message"))}
        case "disconnected":stop(v.str("message"))
        case "error" where id == "connect":stop(v.str("message"))
        default:
            if let task = tasks[id] { transferUpdate(task,v) }
            else if let callback = handlers.removeValue(forKey:id) {callback(v)}
        }
    }
    func select(_ mode:WorkspaceMode) {
        if mode != .files && !canShell {return}
        if mode != .terminal && !hasFiles {return}
        self.mode = mode
        if mode == .files {showSearch = false}
        if mode != .files && terminals.isEmpty {newTerminal(switchMode:false)}
        focusIfNeeded()
    }
    func focusIfNeeded() {
        guard mode != .files else{return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { [weak self] in
            guard let self, self.app?.active === self, self.app?.sheet == nil, !self.showSearch, self.mode != .files else{return}
            self.terminal?.focus()
        }
    }
    func newTerminal(switchMode:Bool = true) {
        guard connected && canShell else{return}
        if terminals.count >= 12 {app?.notify("每个连接最多可打开 12 个终端。");return}
        shellCounter += 1
        let tab = TerminalModel(number:shellCounter) { [weak self] in self?.transport.send($0) }
        terminals.append(tab)
        currentTerminal = tab.id
        if switchMode && mode == .files {mode = .terminal}
        transport.send(["op":"shell","id":tab.id,"cols":96,"rows":26,"flow":true])
        focusIfNeeded()
    }
    func closeTerminal(_ tab:TerminalModel) {
        guard let index = terminals.firstIndex(where:{$0.id == tab.id}) else{return}
        if !tab.ended && !confirm("关闭终端 \(tab.number)？","该终端正在运行的程序可能中止。",button:"关闭终端") {return}
        transport.send(["op":"closeShell","id":tab.id])
        terminals.remove(at:index)
        tab.dispose()
        if currentTerminal == tab.id {
            if terminals.isEmpty {currentTerminal = ""}
            else {currentTerminal = terminals[min(index,terminals.count-1)].id}
        }
        focusIfNeeded()
    }
    func stop(_ reason:String = "") {
        if phase == .stopped {return}
        phase = .stopped
        message = reason
        credential = ""
        question = [:]
        for t in terminals {t.dispose()}
        terminals = []
        transport.stop()
        for job in tasks.values {
            job.status = .failed
            job.detail = "连接已断开"
        }
        tasks = [:]
        conflict = nil
        let pending = handlers
        handlers.removeAll()
        pending.values.forEach { $0(["event":"error","message":"连接已断开。"]) }
        app?.objectWillChange.send()
    }

    func enqueue(upload:Bool,from:String,to:String) {
        guard connected && hasFiles else {return}
        let t = Transfer(self,upload:upload,source:from,destination:to)
        tasks[t.id] = t
        app?.transfers.insert(t,at:0)
        if !showQueue {showQueue = true}
        objectWillChange.send()
        transport.send(["op":upload ? "upload":"download","id":t.id,"path":from,"to":to])
    }
    func transfer(_ from:DirectoryModel, paths:[String]? = nil,destination:String? = nil) {
        guard connected && hasFiles else {return}
        let target = from.remote ? local : remote
        guard !target.busy && target.message.isEmpty else {app?.notify("请先打开可用的目标文件夹。");return}
        for path in paths ?? from.selectedPaths {
            let dst = (destination ?? target.path).appending(path.fileName)
            enqueue(upload:!from.remote,from:path,to:dst)
        }
    }
    func cancel(_ t:Transfer) {
        guard t.status.active else{return}
        if conflict === t {conflict = nil}
        t.status = .cancelling
        transport.send(["op":"cancel","id":t.id])
    }
    func resolveConflict(_ policy:String) {
        guard let t = conflict else{return}
        t.status = .preparing
        conflict = nil
        transport.send(["op":"answer","id":t.id,"data":policy,"accept":true])
    }
    private var refreshWork: DispatchWorkItem?
    private func transferUpdate(_ t:Transfer,_ v:Message) {
        switch v.str("event") {
        case "preparing":if t.status != .cancelling {t.status = .preparing};return
        case "progress":if t.status != .cancelling {t.status = .running};t.progress(v);return
        case "conflict":
            if t.status == .cancelling {return}
            t.status = .conflict
            t.canReplace = v.flag("replace")
            t.oldSize = v.num("size")
            t.total = v.num("total")
            conflict = t
            app?.objectWillChange.send()
            return
        case "complete":
            t.destination = v.str("path")
            t.done = v.num("done")
            t.total = v.num("total")
            t.status = .done
            t.detail = ""
            refreshWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self,self.connected else{return}
                if !self.remote.busy {self.remote.refresh()}
                if !self.local.busy {self.local.refresh()}
            }
            refreshWork = work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2,execute:work)
        case "skipped":t.status = .skipped;t.detail = ""
        case "cancelled":t.status = .cancelled;t.detail = ""
        default:t.status = .failed;t.detail = v.str("message")
        }
        if conflict === t {conflict = nil}
        tasks.removeValue(forKey:t.id)
        objectWillChange.send()
        app?.objectWillChange.send()
    }
}
