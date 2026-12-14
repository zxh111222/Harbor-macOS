import AppKit
import WebKit

@MainActor private func wait(_ seconds:Double) async {
    try? await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000))
}
@MainActor private func until(_ reason:String,limit:Int = 120,_ condition:()->Bool) async throws {
    for _ in 0..<limit {
        if condition(){return}
        await wait(0.08)
    }
    throw ("超时 "+reason).localizedFailure
}
@MainActor private func table(_ view:NSView?,label:String)->NSTableView? {
    if let v = view as? NSTableView,v.accessibilityLabel() == label {return v}
    for child in view?.subviews ?? [] {
        if let result = table(child,label:label) {return result}
    }
    return nil
}
@MainActor private func checkSelection(_ w:NSWindow,_ s:Session,fixture:URL) async throws {
    let files = Set(["index.html","settings.json"])
    let remote = fixture.appendingPathComponent("remote")
    let local = fixture.appendingPathComponent("local")
    guard let source = table(w.contentView,label:"本机文件列表"),
          let destination = table(w.contentView,label:"远程文件列表") else {throw "未找到文件表格。".localizedFailure}
    let indexes = IndexSet(s.local.rows.indices.filter{files.contains(s.local.rows[$0].name)})
    source.selectRowIndexes(indexes,byExtendingSelection:false)
    guard s.local.selection == files else {throw "表格多选未同步。".localizedFailure}
    s.transfer(s.local)
    try await until("多选上传与刷新"){s.runningCount == 0 && !s.remote.busy && files.isSubset(of:Set(s.remote.rows.map(\.name)))}
    for file in files {
        guard try Data(contentsOf:remote.appendingPathComponent(file)) == Data(contentsOf:local.appendingPathComponent(file)) else {throw "多选上传不匹配。".localizedFailure}
    }
    let readme = "README.md"
    guard let row = s.remote.rows.firstIndex(where:{$0.name == readme}) else {throw "没有可供下载的文件。".localizedFailure}
    await wait(0.1)
    destination.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)
    guard s.remote.selection == [readme] else {throw "远程选择未同步。".localizedFailure}
    s.transfer(s.remote)
    try await until("选中下载与刷新"){s.runningCount == 0 && !s.local.busy && s.local.rows.contains{$0.name == readme}}
    guard try Data(contentsOf:remote.appendingPathComponent(readme)) == Data(contentsOf:local.appendingPathComponent(readme)) else {throw "表格下载内容不匹配。".localizedFailure}
    print("PASS native table selections, multiple uploads, download and automatic refresh")
}
@MainActor private func capture(_ window:NSWindow,_ name:String,to directory:URL,tab:TerminalModel? = nil) async throws {
    await wait(0.34)
    guard let v = window.contentView else{return}
    v.layoutSubtreeIfNeeded()
    v.displayIfNeeded()
    guard let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds) else{return}
    v.cacheDisplay(in:v.bounds,to:rep)
    if let web = tab?.web, web.window != nil,web.bounds.width>0,let nsImage = try? await web.takeSnapshot(configuration:nil) {
        NSGraphicsContext.saveGraphicsState()
        if let gc = NSGraphicsContext(bitmapImageRep:rep) {
            NSGraphicsContext.current = gc
            let position = web.convert(web.bounds,to:nil)
            let scale = CGFloat(rep.pixelsWide)/v.bounds.width
            gc.cgContext.scaleBy(x:scale,y:scale)
            nsImage.draw(in:position)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    try rep.representation(using:.png,properties:[:])?.write(to:directory.appendingPathComponent(name+".png"))
    print("VIEW",name,rep.pixelsWide,rep.pixelsHigh)
    fflush(stdout)
}


@MainActor private func checkConfiguration(_ fixture:URL) throws {
    var draft = Draft()
    draft.profile.host = "ssh://sample@[::1]:2200/var/www"
    draft.profile.keyPath = fixture.appendingPathComponent("id_test").path
    let validated = try draft.validate()
    guard validated.host == "::1",validated.user == "sample",validated.port == 2200,validated.remoteDir == "/var/www" else {throw "IPv6 地址解析失败。".localizedFailure}
    var other = validated
    other.host = "example.invalid"
    guard other.credentialID != validated.credentialID else {throw "凭据未按主机隔离。".localizedFailure}
    let configs = SSHConfig.parse("""
    Host staging
        HostName test.example.invalid
        User owner
        Port 2222
        IdentityFile "~/.ssh/sample key"
    Host alpha beta
        Hostname %h.example.invalid
        ProxyJump jump
    Host *
        Port 2201
        User guest
    """)
    guard configs.count==3, configs[0].profile.port==2222, configs[0].profile.keyPath=="~/.ssh/sample key",
          configs[2].profile.host=="beta.example.invalid", configs[2].profile.user=="guest", !configs[2].note.isEmpty else {
        throw "SSH 配置导入失败。".localizedFailure
    }
    print("PASS SSH config, scoped credential IDs and IPv6 parsing")
    // Random, single-use item: never look up any existing user credentials.
    if ProcessInfo.processInfo.environment["HARBOR_CHECK_KEYCHAIN"] == "1" {
        var profile = Profile()
        profile.host = "harbor-qa.invalid"
        profile.user = "qa-"+UUID().uuidString
        profile.login = .password
        let token = UUID().uuidString
        try Keychain.put(token,for:profile)
        defer {try? Keychain.remove(profile.credentialID)}
        guard try Keychain.read(profile.credentialID) == token else {throw "无法读回临时钥匙串项目。".localizedFailure}
        try Keychain.put(token+"-2",for:profile)
        guard try Keychain.read(profile.credentialID) == token+"-2" else {throw "无法修改临时钥匙串项目。".localizedFailure}
        try Keychain.remove(profile.credentialID)
        guard try Keychain.read(profile.credentialID) == nil else {throw "未清理临时钥匙串项目。".localizedFailure}
        print("PASS create/read/update/remove one temporary Keychain item")
    }
}

@MainActor private func check(_ delegate:AppDelegate,config:Message,fixture:URL,out:URL) async throws {
    try checkConfiguration(fixture)
    let app = delegate.model
    let w = delegate.window!
    UserDefaults.standard.set("light",forKey:"theme")
    w.setContentSize(NSSize(width:1150,height:784))
    await wait(0.5)
    try await capture(w,"01-connect",to:out)
    w.setContentSize(NSSize(width:958,height:615))
    try await capture(w,"02-small",to:out)
    w.setContentSize(NSSize(width:1150,height:784))
    app.draft.setService(.ftps)
    try await capture(w,"03-ftps",to:out)
    app.newConnection()
    app.draft.profile.host = "demo@127.0.0.1:"+String(config.num("ssh"))
    app.draft.profile.title = "本机测试服务器"
    app.draft.profile.keyPath = fixture.appendingPathComponent("id_test").path
    app.draft.profile.localDir = fixture.appendingPathComponent("local").path
    app.connect()
    guard let s = app.active else {throw ("无法进入登录页 "+app.draft.error).localizedFailure}
    try await until("登录信任"){s.phase == .trust || s.phase == .stopped}
    guard s.phase == .trust, s.question.str("fingerprint") == config.str("pin") else {throw ("错误的指纹 "+s.message).localizedFailure}
    try await capture(w,"04-trust",to:out)
    s.answer(true)
    try await until("完成登录"){s.connected || s.phase == .stopped}
    guard s.connected,let tab = s.terminal else {throw ("登录失败 "+s.message).localizedFailure}
    try await until("本地和远程文件"){!s.local.busy && !s.remote.busy}
    guard s.local.rows.count>0,s.remote.rows.count>0 else {throw ("文件列表为空 "+s.local.message+" "+s.remote.message).localizedFailure}
    await wait(0.8)
    let ready = try await tab.web.evaluateJavaScript("typeof window.harbor") as? String
    guard ready == "object" else {throw "内嵌终端脚本没有加载。".localizedFailure}
    tab.paste("ls")
    await wait(0.1)
    tab.handle(["op":"input","data":Data([13]).base64EncodedString()])
    await wait(0.3)
    let rendered = try await tab.web.evaluateJavaScript("document.querySelector('.xterm-rows').innerText") as? String ?? ""
    print("TERMINAL",rendered.prefix(280))
    guard rendered.contains("server.conf") else {throw "终端没有显示命令输出。".localizedFailure}
    try await capture(w,"05-split",to:out,tab:tab)
    tab.find("server.conf")
    try await until("终端查找"){tab.matches == "1/1"}
    tab.find("")
    s.select(.files)
    try await capture(w,"06-files",to:out)
    s.remote.go("/网站资源")
    try await until("中文目录"){!s.remote.busy && s.remote.path == "/网站资源"}
    s.remote.back()
    try await until("目录回退"){!s.remote.busy && s.remote.path == "/"}
    s.remote.selection = ["README.md"]
    s.remote.preview()
    try await until("远程文本预览"){app.edit != nil && app.sheet == .editor}
    guard let doc = app.edit,doc.text.contains("本机测试文件") else {throw "无法预览远程文本。".localizedFailure}
    app.sheet = nil
    await wait(0.45)
    s.local.selection = ["index.html"]
    let remotePath = fixture.appendingPathComponent("remote/site.html")
    let target = fixture.appendingPathComponent("local/下载副本.html")
    defer {try? FileManager.default.removeItem(at:remotePath);try? FileManager.default.removeItem(at:target)}
    s.enqueue(upload:true,from:s.local.path.appending("index.html"),to:"/"+remotePath.lastPathComponent)
    try await until("上传"){s.runningCount == 0}
    guard app.transfers.first?.status == .done else {throw ("上传失败 "+(app.transfers.first?.detail ?? "")).localizedFailure}
    s.enqueue(upload:false,from:"/"+remotePath.lastPathComponent,to:target.path)
    try await until("下载"){s.runningCount == 0}
    guard try Data(contentsOf:target) == Data(contentsOf:remotePath) else {throw "下载文件错误。".localizedFailure}
    s.enqueue(upload:false,from:"/"+remotePath.lastPathComponent,to:target.path)
    try await until("同名保护"){s.conflict != nil}
    try await capture(w,"07-conflict",to:out)
    s.resolveConflict("skip")
    try await until("跳过"){s.runningCount == 0}
    app.show(.transfers)
    try await capture(w,"08-queue",to:out)
    s.showQueue = false
    app.cycleSession(forward:true)
    guard app.active === s else {throw "未能从传输队列返回会话。".localizedFailure}
    s.select(.split)
    s.newTerminal()
    await wait(0.65)
    guard s.terminals.count==2 else {throw "第二个终端未创建。".localizedFailure}
    s.currentTerminal = tab.id
    await wait(0.6)
    let restored = try await tab.web.evaluateJavaScript("document.querySelector('.xterm-rows').innerText") as? String ?? ""
    guard restored.contains("server.conf") else {throw "终端标签内容丢失。".localizedFailure}
    UserDefaults.standard.set("dark",forKey:"theme")
    try await capture(w,"09-dark",to:out,tab:tab)
    app.close(s,ask:false)
    app.newConnection()
    try await capture(w,"10-dark-connect",to:out)
    UserDefaults.standard.set("light",forKey:"theme")
    try await until("保存SSH连接"){app.data.profiles.count==1 && app.data.pins.count==1}
    let saved = try String(contentsOf:Storage.file,encoding:.utf8)
    guard !saved.contains(config.str("secret")),!saved.contains("BEGIN OPENSSH") else {throw "配置中发现不应保存的凭据。".localizedFailure}
    print("PASS native UI + SSH key + PTY + folders + upload/download + conflict + history + tab restore")
    app.openProfile(app.data.profiles[0])
    try await until("已保存的配置重新连接"){app.active?.connected == true}
    guard let s2 = app.active else {throw "重连失败。".localizedFailure}
    try await until("加载文件表格"){s2.remote.rows.count > 0 && !s2.local.busy}
    s2.select(.files)
    await wait(0.4)
    try await checkSelection(w,s2,fixture:fixture)
    var p = Profile()
    p.host = "127.0.0.1";p.user = "demo";p.port = Int(config.num("ftps"))
    p.service = .ftps;p.login = .password;p.caPath = fixture.appendingPathComponent("test.crt").path
    p.localDir = fixture.appendingPathComponent("local").path
    app.draft = Draft(p,keep:false)
    app.draft.secret = config.str("secret")
    app.connect()
    try await until("FTPS 登录"){app.active?.connected == true && app.active?.remote.rows.count ?? 0 > 0}
    guard let tls = app.active,tls.mode == .files,tls.terminals.isEmpty else {throw "FTPS 视图有误。".localizedFailure}
    app.cycleSession(forward:true)
    guard app.active === s2 else {throw "无法切换到首个会话。".localizedFailure}
    app.cycleSession(forward:false)
    guard app.active === tls else {throw "无法返回另一个会话。".localizedFailure}
    app.close(tls,ask:false)
    app.close(s2,ask:false)
    print("PASS saved key login, FTPS files-only workspace, terminal search and remote preview")
}

func runUITestIfRequested(_ delegate:AppDelegate) {
    Task { @MainActor in
        do {
            guard let work = ProcessInfo.processInfo.environment["HARBOR_TEST_HOME"],
                  let path = ProcessInfo.processInfo.environment["HARBOR_FIXTURE"] else {throw "缺少隔离测试环境。".localizedFailure}
            let fixture = URL(fileURLWithPath:path)
            let out = URL(fileURLWithPath:work)
            try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
            let source = try Data(contentsOf:fixture.appendingPathComponent("server.json"))
            guard let v = try JSONSerialization.jsonObject(with:source) as? Message, v.str("host") == "127.0.0.1" else {throw "测试配置无效。".localizedFailure}
            try await check(delegate,config:v,fixture:fixture,out:out)
            delegate.model.stopAll()
            fflush(stdout)
            exit(0)
        } catch {
            print("FAIL",error.localizedDescription)
            delegate.model.stopAll()
            fflush(stdout)
            exit(1)
        }
    }
}
