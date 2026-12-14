import SwiftUI
import AppKit

struct SessionPage:View {
    @ObservedObject var session:Session
    @EnvironmentObject var app:AppState
    @AppStorage("splitRatio") var splitRatio = 0.50
    @LocalState private var initialHeight:CGFloat?
    var body:some View {
        if session.connected {
            VStack(spacing:0){
                Header(title:session.profile.name) {
                    StatusDot(color:.sea).help("已连接 \(session.profile.address)")
                    if session.hasFiles && session.canShell {
                        HStack(spacing:2) {
                            ForEach(WorkspaceMode.allCases){mode in
                                let active = session.mode == mode
                                Button { session.select(mode) } label:{
                                    HStack(spacing:6) {
                                        Image(systemName:mode.symbol).font(.system(size:13,weight:.medium))
                                        Text(mode.rawValue).font(.system(size:13,weight:active ? .medium:.regular))
                                    }.padding(.horizontal,11).frame(height:28)
                                        .foregroundStyle(active ? Color.sea:Color.muted)
                                        .background(active ? Color.fieldBG:.clear,in:RoundedRectangle(cornerRadius:6))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
                            }
                        }.padding(3).background(Color.sidebarBG,in:RoundedRectangle(cornerRadius:8)).fixedSize()
                    }
                    Spacer(minLength:0).frame(maxWidth:10)
                    if session.hasFiles {
                        SmallAction("arrow.up.arrow.down.circle","显示或隐藏传输队列",size:17,color:session.showQueue ? .sea:.muted){
                            session.showQueue.toggle()
                        }
                    }
                    SmallAction("power","断开连接",size:16,color:.danger){app.close(session)}
                }
                GeometryReader { geo in
                    VStack(spacing:0) {
                        if session.mode != .files {
                            TerminalArea(session:session)
                                .frame(height:session.mode == .split ? terminalHeight(geo.size.height) : geo.size.height)
                        }
                        if session.mode == .split {
                            ZStack{
                                Color.line
                                Capsule().fill(Color.faint.opacity(0.62)).frame(width:35,height:3)
                            }.frame(height:6).contentShape(Rectangle())
                                .onHover{v in if v {NSCursor.resizeUpDown.push()} else {NSCursor.pop()}}
                                .gesture(DragGesture(minimumDistance:0,coordinateSpace:.global).onChanged { value in
                                    let base = initialHeight ?? terminalHeight(geo.size.height)
                                    initialHeight = base
                                    splitRatio = max(0.18,min(0.8,(base + value.translation.height) / max(1,geo.size.height)))
                                }.onEnded {_ in initialHeight = nil})
                                .onTapGesture(count:2){splitRatio = 0.50}
                        }
                        if session.mode != .terminal {BrowserView(session:session)}
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                if session.showQueue && session.hasFiles {
                    Line()
                    QueueDrawer(session:session).frame(height:session.queue.isEmpty ? 74:session.queue.count == 1 ? 87:132)
                }
                Line()
                HStack(spacing:8){
                    Image(systemName:session.profile.service == .ftp ? "lock.open":"lock.fill")
                        .font(.system(size:10)).foregroundStyle(session.profile.service == .ftp ? Color.warn:Color.sea)
                    Text(session.profile.service.label).fontWeight(.medium)
                    Text("·")
                    Text(session.profile.address).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    if session.mode != .files,let t = session.terminal {TerminalSize(tab:t)}
                    if session.hasFiles {
                        Button {session.showQueue.toggle()} label:{
                            Label(session.runningCount > 0 ? "\(session.runningCount) 项传输中":"传输队列",systemImage:session.showQueue ? "chevron.down":"chevron.up")
                        }.buttonStyle(.plain).padding(.leading,8)
                    }
                }.font(.system(size:11.5)).foregroundStyle(Color.muted).padding(.horizontal,15).frame(height:28).background(Color.panelBG)
            }.background(Color.mainBG)
            .overlay {
                if let task = session.conflict {ConflictView(session:session,task:task)}
            }
        } else {ConnectingView(session:session)}
    }
    private func terminalHeight(_ height:CGFloat)->CGFloat {
        max(118,min(height-217,round(height*splitRatio)))
    }
}
struct TerminalSize:View {
    @ObservedObject var tab:TerminalModel
    var body:some View {
        Text("\(tab.cols) × \(tab.rows)").monospacedDigit()
    }
}
struct TerminalArea:View {
    @ObservedObject var session:Session
    @FocusState private var findFocus:Bool
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:5) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:4) {
                            ForEach(session.terminals) { tab in
                                TabButton(session:session,tab:tab).id(tab.id)
                            }
                        }
                    }.onChange(of:session.currentTerminal) {_,id in proxy.scrollTo(id)}
                }
                SmallAction("plus","新建终端  ⌘T",size:14,color:Color(hex:0xbecedb),side:26){session.newTerminal()}
                CommandMenu(session:session)
                SmallAction("magnifyingglass","查找终端内容  ⌘F",size:14,color:Color(hex:0xbecedb),side:26){session.showSearch.toggle()}
                Menu {
                    Button("复制所选文本"){session.terminal?.copyText()}
                    Button("粘贴"){session.terminal?.pasteClipboard()}
                    Button("全选"){session.terminal?.selectAll()}
                    Divider()
                    Button("放大文字"){session.app?.changeFont(1)}
                    Button("缩小文字"){session.app?.changeFont(-1)}
                    Button("恢复默认字号"){session.app?.changeFont(0)}
                    Divider()
                    Button("清除滚动历史"){session.terminal?.clearScrollback()}
                } label:{
                    Image(systemName:"ellipsis.circle").font(.system(size:15)).foregroundStyle(Color(hex:0xbecedb)).frame(width:25,height:25)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Color(hex:0xbecedb))
            }.padding(.horizontal,10).frame(height:37).background(Color(hex:0x182b3e))
            if let tab = session.terminal {
                ZStack(alignment:.topTrailing) {
                    TerminalPanel(tab:tab,session:session).id(tab.id)
                    if session.showSearch {
                        HStack(spacing:4) {
                            TextField("查找终端内容",text:$session.searchTerm).textFieldStyle(.plain).focused($findFocus).frame(width:180)
                                .onSubmit {tab.find(session.searchTerm)}
                                .onChange(of:session.searchTerm){_,s in tab.find(s)}
                                .onExitCommand {session.showSearch = false}
                            FindResult(tab:tab)
                            SmallAction("chevron.up","上一个",size:12,side:21){tab.find(session.searchTerm,previous:true)}
                            SmallAction("chevron.down","下一个",size:12,side:21){tab.find(session.searchTerm)}
                            SmallAction("xmark","结束查找",size:11,side:21){session.showSearch = false}
                        }.padding(.horizontal,10).frame(height:34)
                            .background(Color.fieldBG,in:RoundedRectangle(cornerRadius:8)).shadow(radius:3)
                            .padding(10).onAppear{findFocus = true}
                            .onDisappear{tab.find("");session.focusIfNeeded()}
                    }
                }
            } else {
                VStack(spacing:10) {
                    Button("打开终端"){session.newTerminal()}.buttonStyle(HarborButton())
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.background(Color.terminalBG)
    }
}
struct FindResult:View {
    @ObservedObject var tab:TerminalModel
    var body:some View {Text(tab.matches).font(.system(size:11)).foregroundStyle(Color.muted)}
}
struct TerminalPanel:View {
    @ObservedObject var tab:TerminalModel
    var session:Session
    var body:some View {
        ZStack(alignment:.bottomLeading) {
            Color.terminalBG
            TerminalSurface(tab:tab).frame(maxWidth:.infinity,maxHeight:.infinity)
            if !tab.status.isEmpty {
                HStack {
                    Text(tab.status).lineLimit(2).foregroundStyle(Color(hex:0xb9cad9))
                    Spacer()
                    if tab.ended {Button("新建终端"){session.newTerminal()}.buttonStyle(HarborButton(compact:true))}
                }.font(.system(size:12.5)).padding(.horizontal,15).padding(.vertical,7).background(Color(hex:0x1d3348))
            }
        }
    }
}
struct TabButton:View {
    @ObservedObject var session:Session
    @ObservedObject var tab:TerminalModel
    @LocalState private var hover = false
    var active:Bool {session.currentTerminal == tab.id}
    var body:some View {
        HStack(spacing:7){
            Image(systemName:"terminal").font(.system(size:12.5)).foregroundStyle(active ? Color(hex:0x69dfc8):Color(hex:0x9dadbc))
            Text("终端 \(tab.number)").font(.system(size:12.5,weight:.medium))
                .foregroundStyle(active ? Color.white:Color(hex:0xb5c4d1))
            if tab.ended {Circle().fill(.orange).frame(width:5,height:5)}
            SmallAction("xmark","关闭此终端",size:10,color:Color(hex:0xaabfd2),side:18){session.closeTerminal(tab)}
        }
        .padding(.leading,10).padding(.trailing,5).frame(height:26)
        .background(active ? Color(hex:0x2b445b):hover ? Color.white.opacity(0.06):.clear,in:RoundedRectangle(cornerRadius:6))
        .onHover{hover = $0}.contentShape(Rectangle())
        .onTapGesture{session.currentTerminal = tab.id;session.focusIfNeeded()}
        .help(tab.title.isEmpty ? "终端 \(tab.number)":tab.title)
    }
}
extension AppState {
    func changeFont(_ delta:Int) {
        let old = active?.terminal?.fontSize ?? 14
        let size = delta == 0 ? 14:min(30,max(10,old+delta))
        UserDefaults.standard.set(size,forKey:"terminalFont")
        for s in sessions {for t in s.terminals {t.setFont()}}
    }
}
