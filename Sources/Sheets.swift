import AppKit
import SwiftUI

struct SheetTitle:View {
    var title:String
    var close:()->Void
    var body:some View {
        HStack {
            Text(title).font(.system(size:18,weight:.semibold)).foregroundStyle(Color.ink)
            Spacer()
            SmallAction("xmark","关闭",size:13,action:close)
                .keyboardShortcut(.cancelAction)
        }.padding(.horizontal,22).frame(height:62)
            .overlay(alignment:.bottom){Line()}
    }
}

struct ImportSheet:View {
    @EnvironmentObject var app:AppState
    @LocalState private var filter = ""
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            SheetTitle(title:"导入 SSH 配置"){app.sheet = nil}
            VStack(alignment:.leading,spacing:14){
                InfoLine(text:"选择一个主机填入连接表单。读取 Host、HostName、User、Port 和首个 IdentityFile，不执行代理、Include 或 Match 命令。")
                HarborInput(title:"",prompt:"筛选主机名或地址",value:$filter,symbol:"magnifyingglass")
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(app.importItems.filter { filter.isEmpty || ($0.profile.name+" "+$0.profile.address).localizedCaseInsensitiveContains(filter) }) { item in
                            HStack(spacing:10) {
                                Image(systemName:"server.rack").foregroundStyle(Color.sea)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(item.profile.name).fontWeight(.medium)
                                    Text(item.profile.address+" · "+item.profile.login.title).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted).font(.system(size:12))
                                    if !item.note.isEmpty {Text(item.note).foregroundStyle(Color.warn).font(.system(size:12))}
                                }
                                Spacer()
                                Button("使用"){app.sheet = nil;app.load(item.profile)}.buttonStyle(HarborButton(tone:.regular,compact:true))
                            }.padding(.vertical,11)
                            Line()
                        }
                    }
                }
                Button("选择其他文件…"){app.importConfig(choose:true)}.buttonStyle(HarborButton(tone:.regular,compact:true))
            }.padding(22)
        }.frame(width:570,height:490).background(Color.mainBG)
    }
}
struct Preferences:View {
    @EnvironmentObject var app:AppState
    @AppStorage("theme") var theme = "system"
    @AppStorage("terminalFont") var font = 14
    @AppStorage("startMode") var mode = WorkspaceMode.split.rawValue
    @AppStorage("showHidden") var hidden = false
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            SheetTitle(title:"设置"){app.sheet = nil}
            ScrollView {
                VStack(alignment:.leading,spacing:17) {
                    HStack {
                        Text("外观")
                        Spacer()
                        Picker("",selection:$theme){
                            Text("跟随系统").tag("system")
                            Text("浅色").tag("light")
                            Text("深色").tag("dark")
                        }.labelsHidden().pickerStyle(.segmented).frame(width:270)
                    }
                    HStack{
                        Text("SSH 连接后打开")
                        Spacer()
                        Picker("",selection:$mode) {
                            ForEach(WorkspaceMode.allCases) { m in Text(m.rawValue).tag(m.rawValue) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width:270)
                    }
                    HStack{
                        Text("终端字号")
                        Spacer()
                        Stepper("\(font) pt",value:$font,in:10...30)
                            .onChange(of:font){_,_ in for s in app.sessions {for tab in s.terminals {tab.setFont()}}}
                    }
                    Toggle("新连接默认显示隐藏文件",isOn:$hidden)
                    Line()
                    Text("已信任的 SSH 主机").font(.system(size:14,weight:.semibold)).foregroundStyle(Color.ink)
                    if app.data.pins.isEmpty {InfoLine(text:"首次连接时核对并信任的主机指纹会显示在这里。")}
                    else {
                        ForEach(app.data.pins.keys.sorted(),id:\.self){id in
                            HStack{
                                VStack(alignment:.leading,spacing:4){
                                    Text(id).fontWeight(.medium)
                                    Text(app.data.pins[id] ?? "").font(.system(size:11,design:.monospaced)).foregroundStyle(Color.muted).textSelection(.enabled)
                                }
                                Spacer()
                                SmallAction("trash","移除主机指纹",color:.danger){app.forgetPin(id)}
                            }
                        }
                    }
                    Line()
                    HStack(spacing:8) {
                        Mark(size:36)
                        Text("Harbor 1.0").font(.system(size:13,weight:.semibold))
                        Spacer()
                        Button("开源许可"){ if let url = Bundle.main.resourceURL?.appendingPathComponent("Licenses"){NSWorkspace.shared.open(url)} }
                            .buttonStyle(HarborButton(tone:.regular,compact:true))
                    }
                }.font(.system(size:13)).foregroundStyle(Color.ink).padding(24)
            }
        }.frame(width:560,height:466).background(Color.mainBG)
    }
}
struct HelpSheet:View {
    @EnvironmentObject var app:AppState
    let keys:[(String,String)] = [("新建连接","⌘ N"),("连接当前配置","⌘ ↩"),("新建终端","⌘ T"),("上一个或下一个会话","⌥ ⌘ ← / →"),("终端、文件、分屏","⌘ 1 / 2 / 3"),("查找终端内容","⌘ F"),("调整终端字号","⌘ + / − / 0"),("切换隐藏文件","⇧ ⌘ ."),("传输队列","⇧ ⌘ T"),("显示或隐藏侧边栏","⌘ \\"),("设置","⌘ ,")]
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            SheetTitle(title:"Harbor 使用帮助"){app.sheet = nil}
            ScrollView {
                VStack(alignment:.leading,spacing:15) {
                    help("通过私钥连接","选择 SSH + SFTP，填写地址、端口和远程用户名。选择私钥文件，例如 ~/.ssh/id_ed25519。口令用于解锁私钥，未加密时留空。也可选择 SSH Agent。")
                    help("核对服务器身份","首次连接应向管理员或通过服务器控制台核对 SHA256 主机指纹。发现指纹意外改变时请先停止连接。")
                    help("传输文件","左侧是本机，右侧是服务器。选中项目后点击上传或下载，也可直接跨栏拖放。双击远程文件可下载到当前本地目录，右键可编辑 UTF-8 文本。")
                    help("使用终端","SSH 支持交互式命令。点击 + 新开终端，拖动分隔条调整高度。SFTP、FTP 和 FTPS 连接只提供文件功能。")
                    Line()
                    Text("常用快捷键").font(.system(size:14,weight:.semibold))
                    ForEach(keys.indices,id:\.self){i in
                        HStack{Text(keys[i].0);Spacer();Text(keys[i].1).font(.system(size:13,weight:.medium,design:.monospaced)).foregroundStyle(Color.muted)}
                    }
                }.padding(23)
            }
        }.frame(width:566,height:548).background(Color.mainBG)
    }
    func help(_ title:String,_ paragraph:String)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.system(size:14,weight:.semibold)).foregroundStyle(Color.ink)
            Text(paragraph).font(.system(size:13)).foregroundStyle(Color.muted).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct PlainEditor:NSViewRepresentable {
    @Binding var text:String
    class Handler:NSObject,NSTextViewDelegate {
        let owner:PlainEditor
        init(_ owner:PlainEditor){self.owner = owner}
        func textDidChange(_ notification:Notification){
            guard let v = notification.object as? NSTextView else{return}
            owner.text = v.string
        }
    }
    func makeCoordinator()->Handler {Handler(self)}
    func makeNSView(context:Context)->NSScrollView {
        let sv = NSTextView.scrollableTextView()
        guard let v = sv.documentView as? NSTextView else{return sv}
        v.isRichText = false
        v.importsGraphics = false
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticLinkDetectionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.allowsUndo = true
        v.font = NSFont.monospacedSystemFont(ofSize:13,weight:.regular)
        v.textContainerInset = NSSize(width:12,height:14)
        v.string = text
        v.delegate = context.coordinator
        return sv
    }
    func updateNSView(_ sv:NSScrollView,context:Context){}
}
struct DocumentSheet: View {
    @EnvironmentObject var app:AppState
    @ObservedObject var doc:RemoteDocument
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:10) {
                Image(systemName:"doc.text").foregroundStyle(Color.sea)
                VStack(alignment:.leading,spacing:3) {
                    Text(doc.name+(doc.dirty ? " · 已修改":"")).font(.system(size:14,weight:.semibold)).lineLimit(1)
                    Text(doc.path).font(.system(size:11.5)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("关闭"){close()}.buttonStyle(HarborButton(tone:.regular,compact:true)).keyboardShortcut(.cancelAction).disabled(doc.saving)
                Button(doc.saving ? "正在保存…":"保存到服务器"){doc.save()}.buttonStyle(HarborButton(compact:true)).keyboardShortcut("s",modifiers:.command).disabled(!doc.dirty || doc.saving)
            }.padding(15)
            Line()
            PlainEditor(text:$doc.text)
            Line()
            HStack {
                if !doc.error.isEmpty {InfoLine(text:doc.error,symbol:"exclamationmark.circle",color:.danger)}
                Spacer()
                Text("UTF-8  ·  \(bytes(Int64(doc.text.utf8.count)))").font(.system(size:11.5)).foregroundStyle(Color.muted)
            }.padding(11)
        }.frame(width:748,height:512).background(Color.mainBG).interactiveDismissDisabled()
    }
    func close(){
        if doc.dirty && !confirm("放弃修改？","关闭后将丢失尚未保存的文本。",button:"放弃修改",destructive:true){return}
        app.sheet = nil
    }
}
