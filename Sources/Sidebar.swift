import AppKit
import SwiftUI

struct Sidebar:View {
    @EnvironmentObject var app:AppState
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:0){
                Spacer()
                SmallAction("sidebar.left","隐藏侧边栏  ⌘\\",size:16){app.sidebar = false}
            }.frame(height:48).background(DragHandle())
            HStack(spacing:7) {
                Mark(size:43)
                Text("Harbor").font(.system(size:23,weight:.bold,design:.rounded)).foregroundStyle(Color.ink)
            }.padding(.leading,2).padding(.bottom,21).frame(maxWidth:.infinity,alignment:.leading)
            .background(DragHandle())
            SideButton(title:"新建连接",image:"plus.circle",active:app.route == .home && !app.editing,badge:"⌘N") {app.newConnection()}
            SideButton(title:"传输队列",image:"arrow.up.arrow.down",active:app.route == .transfers,badge:app.activeTransfers == 0 ? "":String(app.activeTransfers)) {app.show(.transfers)}
                .padding(.top,3)
            Line().padding(.vertical,15).padding(.horizontal,5)
            ScrollView {
                VStack(alignment:.leading,spacing:4) {
                    if !app.sessions.isEmpty {
                        groupTitle("会话",count:app.sessions.count).padding(.bottom,4)
                        ForEach(app.sessions) {session in SessionCell(session:session)}
                        Line().padding(.horizontal,5).padding(.vertical,11)
                    }
                    groupTitle("我的服务器",count:app.data.profiles.count).padding(.bottom,4)
                    if !app.data.profiles.isEmpty {
                        HStack(spacing:6) {
                            Image(systemName:"magnifyingglass").foregroundStyle(Color.faint)
                            TextField("搜索服务器",text:$app.search).textFieldStyle(.plain).font(.system(size:12.5))
                            if !app.search.isEmpty {SmallAction("xmark.circle.fill","清除搜索",size:12,side:15) {app.search = ""}}
                        }.padding(.horizontal,9).frame(height:29)
                            .background(Color.fieldBG.opacity(0.75),in:RoundedRectangle(cornerRadius:7))
                            .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(Color.line))
                            .padding(.bottom,7)
                        ForEach(app.profiles) { p in ServerCell(profile:p) }
                        if app.profiles.isEmpty {Text("未找到匹配的服务器").font(.system(size:12)).foregroundStyle(Color.muted).padding(8)}
                    } else {
                        VStack(spacing:10) {
                            Image(systemName:"server.rack").symbolRenderingMode(.hierarchical)
                                .font(.system(size:30,weight:.light)).foregroundStyle(Color.faint)
                            Text("还没有保存的服务器").font(.system(size:13,weight:.medium)).foregroundStyle(Color.muted)
                            Button("导入 SSH 配置") {app.importConfig()}
                                .buttonStyle(.plain).foregroundStyle(Color.sea).font(.system(size:12.5,weight:.medium))
                        }.frame(maxWidth:.infinity).padding(.vertical,24)
                    }
                }.padding(.vertical,1)
            }.scrollIndicators(.hidden)
            Spacer(minLength:4)
            Line().padding(.horizontal,5).padding(.bottom,10)
            HStack {
                Button {app.sheet = .preferences} label:{
                    Label("设置",systemImage:"gearshape").font(.system(size:13,weight:.medium)).foregroundStyle(Color.muted)
                }.buttonStyle(.plain).help("设置  ⌘,")
                Spacer()
                SmallAction("keyboard","快捷键与使用帮助",size:16) {app.sheet = .help}
            }.padding(.horizontal,7).padding(.bottom,13)
        }
        .padding(.horizontal,13)
        .frame(width:222)
        .background(Color.sidebarBG)
        .overlay(alignment:.trailing){Line(vertical:true)}
    }
    func groupTitle(_ title:String,count:Int)->some View {
        HStack(spacing:5){
            Text(title).font(.system(size:12,weight:.semibold)).foregroundStyle(Color.muted)
            if count>0 {Text("\(count)").font(.system(size:11,weight:.semibold)).foregroundStyle(Color.faint)}
            Spacer()
            if title == "我的服务器" {SmallAction("plus","新建服务器",size:13,side:21){app.newConnection()}}
        }.padding(.horizontal,8).frame(height:21)
    }
}
struct SideButton: View {
    var title:String
    var image:String
    var active:Bool
    var badge:String
    var action:()->Void
    @LocalState private var hover = false
    var body:some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:image).font(.system(size:15,weight:.medium)).frame(width:17)
                Text(title).font(.system(size:14,weight:active ? .semibold:.medium))
                Spacer()
                if !badge.isEmpty {Text(badge).font(.system(size:12,weight:.medium)).foregroundStyle(active ? Color.sea : Color.faint)}
            }.foregroundStyle(active ? Color.sea:Color.ink)
                .padding(.horizontal,11).frame(height:37)
                .background(active ? Color.selectedBG : hover ? Color.faint.opacity(0.10):Color.clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover = $0}.accessibilityAddTraits(active ? .isSelected:[])
    }
}
struct ServerCell:View {
    @EnvironmentObject var app:AppState
    var profile:Profile
    @LocalState private var hover = false
    var active:Bool {app.route == .home && app.draft.profile.id == profile.id}
    var body:some View {
        HStack(spacing:9) {
            Image(systemName:profile.service.symbol).font(.system(size:15,weight:.medium))
                .foregroundStyle(active ? Color.sea : Color.muted).frame(width:19)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:4) {
                    Text(profile.name).font(.system(size:13,weight:.medium)).foregroundStyle(Color.ink).lineLimit(1)
                    if profile.favorite {Image(systemName:"star.fill").font(.system(size:10)).foregroundStyle(.orange)}
                }
                Text(profile.address).font(.system(size:11)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if hover {SmallAction("play.fill","连接",size:12,color:.sea,side:23){app.openProfile(profile)}}
        }.padding(.horizontal,9).frame(height:48)
            .background(active ? Color.selectedBG:hover ? Color.faint.opacity(0.09):Color.clear,in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle()).onHover{hover = $0}
            .onTapGesture(count:2){app.openProfile(profile)}
            .onTapGesture{app.load(profile)}
            .help("\(profile.service.label) · \(profile.address)\n单击编辑，双击连接")
            .contextMenu {
                Button("连接"){app.openProfile(profile)}
                Button("编辑连接"){app.load(profile)}
                Button("复制连接配置"){app.copyProfile(profile)}
                Button(profile.favorite ? "取消收藏":"收藏"){app.toggleFavorite(profile)}
                Divider()
                Button("移除连接",role:.destructive){app.forget(profile)}
            }
            .accessibilityElement(children:.combine)
            .accessibilityAction {app.openProfile(profile)}
    }
}
struct SessionCell:View {
    @EnvironmentObject var app:AppState
    @ObservedObject var session:Session
    @LocalState private var hover = false
    var active:Bool {app.active === session}
    var body:some View {
        Button {app.show(.session(session.id))} label:{
            HStack(spacing:8) {
                StatusDot(color:session.connected ? .sea:session.phase == .stopped ? .danger:.orange)
                Text(session.profile.name).lineLimit(1).font(.system(size:13.5,weight:.medium)).foregroundStyle(active ? Color.sea:Color.ink)
                Spacer(minLength:0)
                if hover {Color.clear.frame(width:21,height:21)}
                else if session.conflict != nil {Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)}
                else if session.runningCount>0 {Text("\(session.runningCount)").font(.system(size:11,weight:.medium)).foregroundStyle(Color.sea)}
            }.padding(.horizontal,9).frame(height:35).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(session.profile.name)
            .accessibilityValue(session.connected ? "已连接":session.phase == .stopped ? "已断开":"正在连接")
            .accessibilityAddTraits(active ? .isSelected:[])
            .background(active ? Color.selectedBG:hover ? Color.faint.opacity(0.1):Color.clear,in:RoundedRectangle(cornerRadius:8))
            .overlay(alignment:.trailing) {
                if hover {SmallAction("xmark","关闭连接",size:11,side:21){app.close(session)}.padding(.trailing,9)}
            }
            .contentShape(Rectangle()).onHover {hover = $0}
            .help(session.profile.address)
            .contextMenu {
                if session.connected && session.canShell {Button("新建终端"){app.show(.session(session.id));session.newTerminal()}}
                if session.phase == .stopped {Button("重新连接"){app.editConnection(session,reconnect:true)}}
                Button("关闭连接"){app.close(session)}
            }
    }
}

struct ConnectingView:View {
    @EnvironmentObject var app:AppState
    @ObservedObject var session:Session
    @LocalState var response = ""
    var body:some View {
        VStack(spacing:0) {
            Header(title:session.profile.name){SmallAction("xmark","关闭连接"){app.close(session)}}
            Spacer()
            VStack(alignment:.leading,spacing:17) {
                HStack(spacing:14) {
                    Image(systemName:icon).font(.system(size:24,weight:.medium))
                        .foregroundStyle(session.phase == .stopped ? Color.danger:Color.sea)
                        .frame(width:49,height:49).background(Color.seaSoft,in:RoundedRectangle(cornerRadius:13))
                    VStack(alignment:.leading,spacing:6) {
                        Text(title).font(.system(size:21,weight:.semibold)).foregroundStyle(Color.ink)
                        Text(session.profile.address).font(.system(size:13,design:.monospaced)).foregroundStyle(Color.muted).textSelection(.enabled)
                    }
                    Spacer()
                    if session.phase == .connecting {ProgressView().controlSize(.small)}
                }
                switch session.phase {
                case .trust:
                    Text("首次连接此主机。请通过服务器控制台或管理员核对指纹，确认一致后再信任。").foregroundStyle(Color.muted).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                    VStack(alignment:.leading,spacing:7) {
                        Text(session.question.str("algorithm")).foregroundStyle(Color.muted)
                        Text(session.question.str("fingerprint")).textSelection(.enabled).foregroundStyle(Color.ink)
                    }.font(.system(size:13,design:.monospaced)).padding(14).frame(maxWidth:.infinity,alignment:.leading)
                        .background(Color.panelBG,in:RoundedRectangle(cornerRadius:9))
                case .challenge:
                    Text(session.question.str("prompt")).foregroundStyle(Color.muted).lineLimit(8).textSelection(.enabled)
                    HarborInput(title:"",prompt:"请输入验证内容",value:$response,symbol:"lock",secure:!session.question.flag("echo"),submit:submit)
                case .stopped:
                    Text(session.message).foregroundStyle(Color.muted).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                default:EmptyView()
                }
                Line()
                HStack(spacing:10) {
                    Spacer()
                    Button(session.phase == .stopped ? "关闭":"取消"){app.close(session)}
                        .buttonStyle(HarborButton(tone:.regular)).keyboardShortcut(.cancelAction)
                    if session.phase == .stopped {
                        Button("修改连接"){app.editConnection(session)}.buttonStyle(HarborButton(tone:.regular))
                        Button("重新连接"){app.editConnection(session,reconnect:true)}.buttonStyle(HarborButton())
                    }
                    if session.phase == .trust {Button("信任并连接"){session.answer(true)}.buttonStyle(HarborButton())}
                    if session.phase == .challenge {Button("继续",action:submit).buttonStyle(HarborButton())}
                }
            }.padding(28).frame(maxWidth:560)
                .background(Color.fieldBG,in:RoundedRectangle(cornerRadius:18))
                .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(Color.line))
                .padding(24)
            Spacer()
        }.background(Color.mainBG)
    }
    func submit(){session.answer(true,value:response);response = ""}
    var title:String {
        switch session.phase {case .trust:return "核对主机指纹";case .challenge:return "需要进一步验证";case .stopped:return "连接已停止";default:return "正在连接…"}
    }
    var icon:String {
        switch session.phase {case .trust:return "checkmark.shield";case .challenge:return "key";case .stopped:return "exclamationmark.triangle";default:return "network"}
    }
}
