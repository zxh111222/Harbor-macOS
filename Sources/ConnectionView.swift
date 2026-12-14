import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Header<Content:View>: View {
    @EnvironmentObject var app:AppState
    var title:String
    @ViewBuilder var content:Content
    var body:some View {
        HStack(spacing:12) {
            if !app.sidebar {
                Color.clear.frame(width:63,height:1)
                SmallAction("sidebar.left","显示侧边栏",size:16){app.sidebar = true}
            }
            Text(title).font(.system(size:15,weight:.semibold)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle).layoutPriority(-1)
            Spacer()
            content
        }.padding(.horizontal,22).frame(height:56)
            .background(DragHandle())
            .overlay(alignment:.bottom) {Line()}
    }
}
struct ConnectionView:View {
    @EnvironmentObject var app:AppState
    var body:some View {
        VStack(spacing:0) {
            Header(title:app.editing ? "编辑连接" : "新建连接") {
                Button {app.importConfig()} label:{
                    Label("导入 SSH 配置",systemImage:"square.and.arrow.down")
                }.buttonStyle(HarborButton(tone:.regular,compact:true))
                .help("从 ~/.ssh/config 或其他配置文件中选择主机")
                SmallAction("questionmark.circle","使用帮助",size:16){app.sheet = .help}
            }
            GeometryReader { geo in
                let compact = geo.size.height < 675
                let heroHeight:CGFloat = compact ? 66:119
                ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment:.leading,spacing:0) {
                        ZStack(alignment:.leading) {
                            HStack(spacing:0){
                                Spacer()
                                Coast().frame(width:compact ? 203:min(350,geo.size.width*0.43),height:heroHeight)
                            }
                            VStack(alignment:.leading,spacing:compact ? 5:10){
                                Text(app.editing ? app.draft.profile.name : "连接远程服务器")
                                    .font(.system(size:compact ? 22:28,weight:.bold)).foregroundStyle(Color.ink)
                                    .lineLimit(1).truncationMode(.middle)
                                Text("运行命令，在本机与服务器之间传输文件。")
                                    .font(.system(size:14)).foregroundStyle(Color.muted)
                            }.frame(maxWidth:min(390,geo.size.width*0.5),alignment:.leading)
                        }.frame(height:heroHeight)
                        Line().padding(.bottom,compact ? 12:20)
                        ConnectionFields(draft:$app.draft,compact:compact)
                        Color.clear.frame(height:1).id("form-end")
                    }
                    .frame(maxWidth:664)
                    .padding(.horizontal,34).padding(.top,compact ? 6:14).padding(.bottom,compact ? 9:26)
                    .frame(maxWidth:.infinity,minHeight:geo.size.height,alignment:.center)
                }
                .onChange(of:app.draft.error) {_,s in if !s.isEmpty {withAnimation { reader.scrollTo("form-end",anchor:.bottom) }}}
                .onChange(of:app.draft.showAdvanced){_,expanded in if expanded {withAnimation { reader.scrollTo("form-end",anchor:.bottom) }}}
                }
            }
        }.background(Color.mainBG)
    }
}

struct ConnectionFields:View {
    @EnvironmentObject var app:AppState
    @Binding var draft: Draft
    let compact: Bool
    var profile:Profile { draft.profile }
    var body:some View {
        VStack(alignment:.leading,spacing:compact ? 10:17) {
            HStack(spacing:10) {
                ForEach(Service.allCases) { service in
                    ServiceCard(service:service,selected:profile.service == service,compact:compact) {draft.setService(service)}
                }
            }.accessibilityElement(children:.contain).accessibilityLabel("连接协议")
            HStack(alignment:.bottom,spacing:16) {
                HarborInput(title:"主机地址",prompt:"主机名、IP 或 user@host",value:$draft.profile.host,symbol:"globe") {draft.parseAddress()}
                HarborInput(title:"端口",prompt:"22",value:$draft.port).frame(width:100)
            }
            HStack(alignment:.bottom,spacing:16) {
                HarborInput(title:"用户名",prompt:"远程登录用户名",value:$draft.profile.user,symbol:"person")
                HarborInput(title:"连接名称",prompt:"如 生产服务器",value:$draft.profile.title,symbol:"tag",hint:"选填")
            }
            if profile.service.isSSH {
                VStack(alignment:.leading,spacing:7) {
                    SectionLabel("认证方式")
                    HStack(spacing:4) {
                        ForEach(Login.allCases) { login in
                            let active = profile.login == login
                            Button {
                                if !active {draft.profile.login = login;draft.secret = "";draft.profile.remember = false;draft.error = ""}
                            } label:{
                                HStack(spacing:7) {
                                    Image(systemName:login.symbol).font(.system(size:13))
                                    Text(login.title).font(.system(size:13,weight:active ? .semibold:.regular)).lineLimit(1)
                                }
                                .foregroundStyle(active ? Color.sea:Color.muted)
                                .frame(maxWidth:.infinity).frame(height:32)
                                .background(active ? Color.fieldBG:.clear,in:RoundedRectangle(cornerRadius:7))
                                .shadow(color:.black.opacity(active ? 0.06:0),radius:2,y:1)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
                        }
                    }.padding(3).background(Color.sidebarBG,in:RoundedRectangle(cornerRadius:9))
                }
            }
            credentials
            if profile.service == .ftp {
                InfoLine(text:"FTP 明文传输账号、密码和文件，建议优先选择 SFTP 或 FTPS。",symbol:"exclamationmark.triangle",color:.warn)
            }
            if profile.service == .ftps {
                HStack {
                    SectionLabel("TLS 模式")
                    Picker("",selection:$draft.profile.implicit) {
                        Text("显式 TLS").tag(false)
                        Text("隐式 TLS").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:210)
                        .onChange(of:profile.implicit) {_,v in
                            if draft.port == "21" || draft.port == "990" { draft.port = v ? "990":"21" }
                        }
                    Spacer()
                    Text("验证服务器证书").font(.system(size:12)).foregroundStyle(Color.muted)
                }
            }
            HStack(spacing:20) {
                Toggle("保存到服务器列表",isOn:$draft.keep)
                    .onChange(of:draft.keep){_,v in if !v {draft.profile.remember = false}}
                if draft.keep && profile.login.usesSecret {
                    Toggle(profile.login == .key ? "在钥匙串记住口令":"在钥匙串记住密码",isOn:$draft.profile.remember)
                }
                Spacer()
                Button {draft.showAdvanced.toggle()} label:{
                    HStack(spacing:5){
                        Text("高级选项")
                        Image(systemName:draft.showAdvanced ? "chevron.up":"chevron.down").font(.system(size:10,weight:.semibold))
                    }.foregroundStyle(Color.sea)
                }.buttonStyle(.plain)
            }.toggleStyle(.checkbox).font(.system(size:13)).foregroundStyle(Color.ink)
            if draft.showAdvanced {
                VStack(spacing:14) {
                    HStack(alignment:.top,spacing:14) {
                        FilePickerField(title:"本地起始目录",prompt:"个人目录",path:$draft.profile.localDir,folder:true)
                        HarborInput(title:"远程起始目录",prompt:"登录目录，如 /var/www",value:$draft.profile.remoteDir,symbol:"folder")
                    }
                    if profile.service == .ftps {
                        FilePickerField(title:"自定义 CA 证书 · 选填",prompt:"默认使用系统信任的证书",path:$draft.profile.caPath)
                    }
                }
                .padding(14).background(Color.panelBG,in:RoundedRectangle(cornerRadius:10))
            }
            if !draft.error.isEmpty {
                InfoLine(text:draft.error,symbol:"exclamationmark.circle.fill",color:.danger)
            }
            Line()
            HStack(spacing:10) {
                if app.editing {
                    Button("移除连接"){app.forget(profile)}.buttonStyle(.plain).foregroundStyle(Color.danger)
                } else {
                    Image(systemName:"lock.shield").foregroundStyle(Color.faint).font(.system(size:14))
                    Text(profile.login == .key ? "私钥文件仅在本机读取" : "连接配置保存在本机")
                        .font(.system(size:12)).foregroundStyle(Color.muted)
                }
                Spacer()
                Button(app.editing ? "保存更改":"仅保存"){app.saveOnly()}
                    .buttonStyle(HarborButton(tone:.regular))
                Button {app.connect()} label:{
                    HStack(spacing:14){
                        Text("连接")
                        Image(systemName:"arrow.right").font(.system(size:14,weight:.semibold))
                    }.frame(minWidth:74)
                }.buttonStyle(HarborButton()).help("连接服务器  ⌘↩")
            }
        }.onChange(of:profile.host) {_,_ in if !draft.error.isEmpty {draft.error = ""}}
    }
    @ViewBuilder var credentials:some View {
        switch profile.login {
        case .key:
            HStack(alignment:.top,spacing:16) {
                FilePickerField(title:"私钥文件",prompt:"选择或拖入私钥文件",path:$draft.profile.keyPath,key:true)
                HarborInput(title:"私钥口令",prompt:credentialHint("未加密可留空"),value:$draft.secret,symbol:"lock",hint:"选填",secure:true,submit:{app.connect()})
                    .frame(width:236)
            }
        case .password:
            HarborInput(title:"密码",prompt:credentialHint("请输入登录密码"),value:$draft.secret,symbol:"lock",secure:true,submit:{app.connect()})
        case .agent:
            InfoLine(text:"使用当前 SSH Agent 中已加载的密钥。若密钥需要授权，连接时请按系统提示确认。",symbol:"person.badge.key")
                .padding(14).background(Color.panelBG,in:RoundedRectangle(cornerRadius:9))
        case .interactive:
            InfoLine(text:"连接后按服务器提示输入密码或一次性验证码。此模式不保存验证内容。",symbol:"ellipsis.message")
                .padding(14).background(Color.panelBG,in:RoundedRectangle(cornerRadius:9))
        }
    }
    func credentialHint(_ normal:String)->String {
        draft.hasStoredSecret && profile.remember && Int(draft.port) == profile.port ? "已保存，留空使用原凭据" : normal
    }
}
struct ServiceCard:View {
    let service:Service
    let selected:Bool
    let compact:Bool
    let action:()->Void
    @LocalState private var hover = false
    var body:some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:7) {
                    Image(systemName:service.symbol).font(.system(size:15,weight:.medium))
                    Text(service.label).font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.84)
                    Spacer(minLength:0)
                    if selected {Image(systemName:"checkmark.circle.fill").font(.system(size:13))}
                }.foregroundStyle(selected ? Color.sea : Color.ink)
                Text(service.summary).font(.system(size:12)).foregroundStyle(selected ? Color.sea : Color.muted)
            }
            .padding(.horizontal,13).frame(maxWidth:.infinity,alignment:.leading).frame(height:compact ? 58:68)
            .background(selected ? Color.seaSoft:hover ? Color.panelBG:Color.fieldBG,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(selected ? Color.sea : hover ? Color.faint:Color.line,lineWidth:selected ? 1.5:1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover{hover = $0}
        .accessibilityAddTraits(selected ? .isSelected:[])
    }
}
struct FilePickerField:View {
    let title:String
    let prompt:String
    @Binding var path:String
    var key = false
    var folder = false
    @LocalState private var over = false
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            SectionLabel(title)
            HStack(spacing:8){
                Image(systemName:key ? "key":"folder").font(.system(size:14)).foregroundStyle(Color.faint)
                TextField(prompt,text:$path)
                    .font(.system(size:13)).textFieldStyle(.plain).accessibilityLabel(title)
                    .help(path.isEmpty ? prompt:path).foregroundStyle(Color.ink)
                if !path.isEmpty {SmallAction("xmark.circle.fill","清除",size:12,side:16){path = ""}}
                Line(vertical:true).frame(height:17)
                Button(action:choose) {Text("选择…").foregroundStyle(Color.sea).font(.system(size:13,weight:.medium)).frame(height:27).contentShape(Rectangle())}.buttonStyle(.plain)
            }
            .padding(.horizontal,11).frame(height:38)
            .background(Color.fieldBG,in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(over ? Color.sea:Color.fieldLine,lineWidth:over ? 2:1))
            .dropDestination(for:URL.self){urls,_ in
                guard let u = urls.first,u.isFileURL else {return false}
                path = u.path.shortPath
                return true
            } isTargeted: { over = $0 }
        }
    }
    func choose(){
        let dir = path.isEmpty ? (key ? "~/.ssh".expanded : NSHomeDirectory()) : path.expanded.parent
        if let u = choosePath(title:title,initial:URL(fileURLWithPath:dir),folder:folder,hidden:key) {path = u.path.shortPath}
    }
}
