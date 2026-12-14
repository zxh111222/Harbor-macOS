import AppKit
import SwiftUI

enum Route: Hashable {case home, transfers, session(UUID)}
enum PageSheet: String,Identifiable { case preferences, help, importer, editor; var id:String {rawValue} }

final class AppState: ObservableObject {
    @Published var data = ServerData()
    @Published var route = Route.home
    @Published var draft = Draft()
    @Published var sessions: [Session] = []
    @Published var transfers: [Transfer] = []
    @Published var sidebar = true
    @Published var sheet: PageSheet?
    @Published var toast: String?
    @Published var search = ""
    @Published var importItems: [SSHConfig.Item] = []
    @Published var edit: RemoteDocument?
    var saveAllowed = true
    weak var window: NSWindow?
    var active: Session? {
        guard case let .session(id) = route else {return nil}
        return sessions.first { $0.id == id }
    }
    var profiles: [Profile] {
        data.profiles.filter {search.isEmpty || ($0.name+" "+$0.address).localizedCaseInsensitiveContains(search)}
        .sorted {
            if $0.favorite != $1.favorite {return $0.favorite}
            return ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast)
        }
    }
    var editing: Bool { data.profiles.contains { $0.id == draft.profile.id } }
    var activeTransfers: Int {transfers.filter {$0.status.active}.count}
    init() {
        do {data = try Storage.load()}
        catch {saveAllowed = false;draft.error = "无法读取服务器列表，已暂停写入以保护原文件。\(error.localizedDescription)"}
    }
    func notify(_ message:String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline:.now()+3.8) { [weak self] in
            if self?.toast == message {self?.toast = nil}
        }
    }
    func persist() {
        guard saveAllowed else {notify("配置文件不可读，未保存更改。");return}
        do { try Storage.save(data) }
        catch {notify("无法保存连接。\(error.localizedDescription)")}
    }
    func show(_ newRoute: Route) {
        route = newRoute
        if let s = active {s.focusIfNeeded()}
    }
    func cycleSession(forward:Bool) {
        guard !sessions.isEmpty else {return}
        let current = sessions.firstIndex { route == .session($0.id) }
        let start = current ?? (forward ? -1 : 0)
        let index = (start + sessions.count + (forward ? 1 : -1)) % sessions.count
        show(.session(sessions[index].id))
    }
    func newConnection() {
        draft = Draft()
        show(.home)
    }
    func load(_ profile:Profile) {
        draft = Draft(profile)
        show(.home)
    }
    func copyProfile(_ profile:Profile) {
        var p = profile
        p.id = UUID()
        p.title = profile.name + " 副本"
        p.remember = false
        p.lastUsed = nil
        load(p)
    }
    func importConfig(choose:Bool = false) {
        var file = URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent(".ssh/config")
        if choose || !FileManager.default.isReadableFile(atPath:file.path) {
            guard let url = choosePath(title:"选择 SSH 配置文件",initial:file.deletingLastPathComponent(),hidden:true) else {return}
            file = url
        }
        do {
            let handle = try FileHandle(forReadingFrom:file)
            defer { try? handle.close() }
            let contents = try handle.read(upToCount:2*1024*1024) ?? Data()
            let entries = SSHConfig.parse(String(decoding:contents,as:UTF8.self))
            guard !entries.isEmpty else {notify("未找到单独命名的 Host 配置。");return}
            importItems = entries
            sheet = .importer
        } catch {notify(error.localizedDescription)}
    }
    func toggleFavorite(_ p:Profile) {
        guard let index = data.profiles.firstIndex(where:{$0.id == p.id}) else {return}
        data.profiles[index].favorite.toggle()
        if draft.profile.id == p.id {draft.profile.favorite = data.profiles[index].favorite}
        persist()
    }
    func forget(_ p:Profile) {
        guard confirm("移除“\(p.name)”？","将移除本机保存的连接及其钥匙串凭据。远程文件不受影响。",button:"移除",destructive:true) else {return}
        if p.remember {
            do {try Keychain.remove(p.credentialID)} catch {notify(error.localizedDescription);return}
        }
        data.profiles.removeAll {$0.id == p.id}
        data.locations = data.locations?.filter {!$0.key.hasPrefix(p.id.uuidString+"@")}
        persist()
        if draft.profile.id == p.id {draft = Draft()}
    }
    func forgetPin(_ id:String) {
        guard confirm("移除已信任的主机指纹？","下次连接 \(id) 时会要求重新核对指纹。请先确认服务器的主机密钥确实发生了变化。",button:"移除",destructive:true) else{return}
        data.pins.removeValue(forKey:id)
        persist()
    }
    func saveProfile(_ value:Profile, secret:String, preserve:Bool) -> Profile {
        var p = value
        let index = data.profiles.firstIndex { $0.id == p.id }
        let old = index.map {data.profiles[$0]}
        if !saveAllowed {notify("连接配置未保存，原文件读取失败。");return p}
        do {
            if p.remember {
                if !secret.isEmpty {try Keychain.put(secret,for:p)}
                else if !preserve {p.remember = false}
            }
            if let old,old.remember,(!p.remember || old.credentialID != p.credentialID) {
                try Keychain.remove(old.credentialID)
            }
        } catch {
            p.remember = false
            notify(error.localizedDescription)
        }
        if let index {data.profiles[index] = p}
        else {data.profiles.append(p)}
        persist()
        return p
    }
    func saveOnly() {
        draft.keep = true
        do {
            let p = try draft.validate()
            let updated = saveProfile(p,secret:draft.secret,preserve:draft.hasStoredSecret)
            draft = Draft(updated)
            if toast == nil {notify("已保存到服务器列表")}
        } catch {draft.error = error.localizedDescription}
    }
    func openProfile(_ p:Profile) {
        load(p)
        if p.login == .password && !p.remember {draft.error = "请输入密码后连接。";return}
        connect()
    }
    func connect() {
        do {
            draft.error = ""
            let p = try draft.validate()
            var secret = draft.secret
            if draft.hasStoredSecret && secret.isEmpty && p.remember {
                if let existing = try Keychain.read(p.credentialID) {secret = existing}
                else {draft.profile.remember = false;draft.existingCredential = nil;throw "钥匙串中找不到原凭据，请重新填写。".localizedFailure}
            }
            if p.service == .ftp {
                guard confirm("使用明文 FTP 连接？","\(p.host) 上的 FTP 会明文传输用户名、密码和文件。请仅在可信网络中使用，或改用 SFTP、FTPS。",button:"继续连接") else{return}
            }
            let session = Session(app:self,profile:p,keep:draft.keep)
            sessions.append(session)
            draft.secret = ""
            show(.session(session.id))
            session.start(secret)
        } catch {draft.error = error.localizedDescription}
    }
    func finishLogin(_ session:Session, secret:String) {
        if session.keep {
            var p = session.profile
            p.lastUsed = Date()
            if secret.isEmpty {p.remember = false}
            p = saveProfile(p,secret:secret,preserve:false)
            session.profile = p
            if draft.profile.id == p.id && route != .home {draft = Draft(p)}
        } else if draft.profile.id == session.profile.id && route != .home {
            draft = Draft()
        }
        objectWillChange.send()
    }
    func editConnection(_ session: Session, reconnect:Bool = false) {
        var p = session.profile
        if let stored = data.profiles.first(where:{$0.id == p.id && $0.credentialID == p.credentialID}) {
            p.remember = stored.remember
        } else {p.remember = false}
        close(session,ask:false)
        draft = Draft(p,keep:session.keep)
        show(.home)
        if reconnect {
            if p.login == .password && !p.remember {draft.error = "请输入密码后重新连接。"}
            else {connect()}
        }
    }
    func close(_ s: Session,ask:Bool = true) {
        let count = transfers.filter {$0.sessionID == s.id && $0.status.active}.count
        if ask && s.connected {
            let info = count > 0 ? "还有 \(count) 项传输未完成，断开后将取消这些传输。" : "此连接中的所有终端和文件会话都将关闭。"
            guard confirm("断开与“\(s.profile.name)”的连接？",info,button:"断开连接",destructive:count>0) else {return}
        }
        s.stop()
        sessions.removeAll {$0.id == s.id}
        if route == .session(s.id) {show(sessions.last.map{Route.session($0.id)} ?? .home)}
    }
    func session(_ id:UUID) -> Session? {sessions.first {$0.id == id}}
    func retry(_ item:Transfer) {
        guard let s = session(item.sessionID),s.connected else {notify("请先重新连接服务器。");return}
        s.enqueue(upload:item.upload,from:item.source,to:item.destination)
    }
    func clearFinished(){transfers.removeAll {!$0.status.active}}
    func stopAll() {for s in sessions {s.stop()}}
    func canQuit() -> Bool {
        if sheet == .editor && edit?.dirty == true && !confirm("放弃文本更改并退出？","文件有尚未保存的更改。",button:"放弃并退出",destructive:true) {return false}
        if activeTransfers>0 {return confirm("取消传输并退出？","仍有 \(activeTransfers) 项传输未完成。",button:"退出",destructive:true)}
        if sessions.contains(where:{$0.connected}) {return confirm("退出 Harbor？","所有远程连接都将关闭。",button:"退出")}
        return true
    }
}

@discardableResult func confirm(_ title:String,_ message:String,button:String,destructive:Bool = false) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = destructive ? .warning : .informational
    let main = alert.addButton(withTitle:button)
    main.hasDestructiveAction = destructive
    let cancel = alert.addButton(withTitle:"取消")
    cancel.keyEquivalent = "\u{1b}"
    if destructive {main.keyEquivalent = "";alert.window.defaultButtonCell = cancel.cell as? NSButtonCell}
    return alert.runModal() == .alertFirstButtonReturn
}
func choosePath(title:String,initial:URL? = nil,folder:Bool = false,hidden:Bool = false) -> URL? {
    let panel = NSOpenPanel()
    panel.title = title
    panel.prompt = "选择"
    panel.directoryURL = initial
    panel.showsHiddenFiles = hidden
    panel.canChooseFiles = !folder
    panel.canChooseDirectories = folder
    panel.canCreateDirectories = folder
    return panel.runModal() == .OK ? panel.url : nil
}
