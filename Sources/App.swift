import AppKit
import SwiftUI
import Darwin

struct RootView:View {
    @EnvironmentObject var app:AppState
    @AppStorage("theme") var theme = "system"
    var body:some View {
        HStack(spacing:0) {
            if app.sidebar {Sidebar()}
            Group {
                switch app.route {
                case .home:ConnectionView().id(app.draft.profile.id)
                case .transfers:TransfersView()
                case let .session(id):
                    if let s = app.session(id) {SessionPage(session:s).id(id)}
                    else {ConnectionView()}
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .tint(Color.sea)
        .background(Color.mainBG)
        .overlay(alignment:.bottom) {
            if let toast = app.toast {
                HStack(spacing:12) {
                    Text(toast).font(.system(size:13,weight:.medium)).foregroundStyle(.white).lineLimit(4)
                    SmallAction("xmark","关闭提示",size:11,color:.white,side:20){app.toast = nil}
                }
                .padding(.horizontal,14).padding(.vertical,9)
                .background(Color(hex:0x1c3447).opacity(0.97),in:RoundedRectangle(cornerRadius:11))
                .shadow(color:.black.opacity(0.17),radius:11,y:4).padding(.bottom,26).padding(.horizontal,30)
            }
        }
        .sheet(item:$app.sheet,onDismiss:{app.edit = nil}) { sheet in
            Group{
                switch sheet {
                case .preferences:Preferences()
                case .help:HelpSheet()
                case .importer:ImportSheet()
                case .editor: if let doc = app.edit {DocumentSheet(doc:doc)}
                }
            }.environmentObject(app).tint(Color.sea)
        }
        .onChange(of:theme,initial:true){_,newValue in
            NSApplication.shared.appearance = newValue == "dark" ? NSAppearance(named:.darkAqua) : newValue == "light" ? NSAppearance(named:.aqua) : nil
        }
        .ignoresSafeArea()
    }
}

@main
struct HarborApp {
    static func main(){
        signal(SIGPIPE,SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        #if HARBOR_TEST
        app.setActivationPolicy(.accessory)
        #else
        app.setActivationPolicy(.regular)
        #endif
        app.delegate = delegate
        withExtendedLifetime(delegate) {app.run()}
    }
}

final class AppDelegate:NSObject,NSApplicationDelegate,NSWindowDelegate,NSMenuItemValidation {
    let model = AppState()
    var window:NSWindow!
    var keyHandler:Any?
    func applicationDidFinishLaunching(_ notification:Notification) {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width:1280,height:820)
        let size = CGSize(width:min(1160,screen.width-48),height:min(790,screen.height-44))
        let rect = NSRect(origin:.zero,size:size)
        window = NSWindow(contentRect:rect,styleMask:[.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.title = "Harbor"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width:954,height:608)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.delegate = self
        let host = NSHostingView(rootView:RootView().environmentObject(model))
        host.sizingOptions = []
        host.frame = rect
        window.contentView = host
        window.center()
        #if !HARBOR_TEST
        window.setFrameAutosaveName("Harbor.MainWindow")
        #endif
        model.window = window
        makeMenu()
        keyHandler = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            return self?.capture(event) == true ? nil : event
        }
        #if HARBOR_TEST
        window.orderBack(nil)
        runUITestIfRequested(self)
        #else
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        #endif
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        window.makeKeyAndOrderFront(nil);return true
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        model.canQuit() ? .terminateNow:.terminateCancel
    }
    func applicationWillTerminate(_ notification:Notification) {
        model.stopAll()
        if let keyHandler {NSEvent.removeMonitor(keyHandler)}
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        NSApp.terminate(nil)
        return false
    }
    func capture(_ event:NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard NSApp.keyWindow === window,model.sheet == nil,flags.contains(.command) else{return false}
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if let terminal = model.active?.terminal,terminal.focused,flags == .command {
            switch key {
            case "c":terminal.copyText();return true
            case "v":terminal.pasteClipboard();return true
            case "a":terminal.selectAll();return true
            default:break
            }
        }
        if key == "=" || key == "+" {model.changeFont(1);return true}
        if key == "w",flags == .command,let s = model.active {
            if s.connected,s.mode != .files,s.terminals.count>1,let tab = s.terminal {s.closeTerminal(tab)}
            else {model.close(s)}
            return true
        }
        return false
    }
    func makeMenu(){
        let main = NSMenu()
        func menu(_ title:String)->NSMenu {
            let m = NSMenu(title:title)
            let item = NSMenuItem(title:title,action:nil,keyEquivalent:"")
            item.submenu = m
            main.addItem(item)
            return m
        }
        let appMenu = menu("Harbor")
        func add(_ m:NSMenu,_ label:String,_ action:Selector,_ key:String = "",_ mods:NSEvent.ModifierFlags = .command,_ target:AnyObject? = nil) {
            let item = NSMenuItem(title:label,action:action,keyEquivalent:key)
            item.keyEquivalentModifierMask = mods
            item.target = target
            m.addItem(item)
        }
        func own(_ m:NSMenu,_ label:String,_ tag:Int,_ key:String = "",_ mods:NSEvent.ModifierFlags = .command) {
            add(m,label,#selector(command(_:)),key,mods,self)
            m.items.last?.tag = tag
        }
        add(appMenu,"关于 Harbor",#selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        appMenu.addItem(.separator())
        own(appMenu,"设置…",1,",")
        appMenu.addItem(.separator())
        add(appMenu,"隐藏 Harbor",#selector(NSApplication.hide(_:)),"h")
        add(appMenu,"隐藏其他",#selector(NSApplication.hideOtherApplications(_:)),"h",[.option,.command])
        add(appMenu,"显示全部",#selector(NSApplication.unhideAllApplications(_:)))
        appMenu.addItem(.separator())
        add(appMenu,"退出 Harbor",#selector(NSApplication.terminate(_:)),"q")
        let conn = menu("连接")
        own(conn,"新建连接",2,"n")
        own(conn,"导入 SSH 配置…",3,"i",[.command,.shift])
        own(conn,"连接当前配置",4,"\r")
        own(conn,"新建终端",5,"t")
        conn.addItem(.separator())
        own(conn,"上一个会话",19,String(UnicodeScalar(NSLeftArrowFunctionKey)!),[.option,.command])
        own(conn,"下一个会话",20,String(UnicodeScalar(NSRightArrowFunctionKey)!),[.option,.command])
        conn.addItem(.separator())
        own(conn,"断开连接",6,"d",[.command,.shift])
        add(conn,"关闭窗口",#selector(NSWindow.performClose(_:)),"w")
        let edit = menu("编辑")
        add(edit,"撤销",Selector(("undo:")),"z")
        add(edit,"重做",Selector(("redo:")),"z",[.command,.shift])
        edit.addItem(.separator())
        add(edit,"剪切",#selector(NSText.cut(_:)),"x")
        add(edit,"复制",#selector(NSText.copy(_:)),"c")
        add(edit,"粘贴",#selector(NSText.paste(_:)),"v")
        add(edit,"全选",#selector(NSText.selectAll(_:)),"a")
        edit.addItem(.separator())
        own(edit,"查找终端内容",7,"f")
        own(edit,"清除终端滚动历史",8,"k")
        let view = menu("显示")
        own(view,"终端",9,"1")
        own(view,"文件",10,"2")
        own(view,"分屏",11,"3")
        view.addItem(.separator())
        own(view,"传输队列",12,"t",[.command,.shift])
        own(view,"显示或隐藏侧边栏",13,"\\")
        own(view,"切换隐藏文件",14,".",[.command,.shift])
        view.addItem(.separator())
        own(view,"放大终端文字",15,"+")
        own(view,"缩小终端文字",16,"-")
        own(view,"恢复默认字号",17,"0")
        add(view,"进入全屏幕",#selector(NSWindow.toggleFullScreen(_:)),"f",[.control,.command])
        let windows = menu("窗口")
        add(windows,"最小化",#selector(NSWindow.performMiniaturize(_:)),"m")
        add(windows,"缩放",#selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = windows
        let help = menu("帮助")
        own(help,"Harbor 使用帮助",18,"/",[.command,.shift])
        NSApp.mainMenu = main
    }
    @objc func command(_ item:NSMenuItem) {
        guard model.sheet == nil else{return}
        let s = model.active
        switch item.tag {
        case 1:model.sheet = .preferences
        case 2:model.newConnection()
        case 3:model.importConfig()
        case 4:model.connect()
        case 5:s?.newTerminal()
        case 6:if let s {model.close(s)}
        case 7:if let s {if s.mode == .files {s.select(.terminal)};s.showSearch.toggle()}
        case 8:s?.terminal?.clearScrollback()
        case 9:s?.select(.terminal)
        case 10:s?.select(.files)
        case 11:s?.select(.split)
        case 12:model.show(.transfers)
        case 13:model.sidebar.toggle()
        case 14:if let s {let next = !s.pane.showHidden;s.local.showHidden = next;s.remote.showHidden = next}
        case 15:model.changeFont(1)
        case 16:model.changeFont(-1)
        case 17:model.changeFont(0)
        case 18:model.sheet = .help
        case 19,20:model.cycleSession(forward:item.tag == 20)
        default:break
        }
    }
    func validateMenuItem(_ menuItem:NSMenuItem)->Bool {
        if model.sheet != nil {return false}
        let s = model.active
        switch menuItem.tag {
        case 4:return model.route == .home
        case 5,7,8,9,15,16,17:return s?.connected == true && s?.canShell == true
        case 6:return s != nil
        case 10,14:return s?.connected == true && s?.hasFiles == true
        case 11:return s?.connected == true && s?.hasFiles == true && s?.canShell == true
        case 19,20:return !model.sessions.isEmpty
        default:return true
        }
    }
}
