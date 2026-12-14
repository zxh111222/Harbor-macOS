import Foundation
import WebKit
import AppKit
import SwiftUI

private final class TerminalBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var model: TerminalModel?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,let v = message.body as? Message else {return}
        model?.handle(v)
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        decisionHandler(url?.isFileURL == true && url?.lastPathComponent == "index.html" && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {model?.reload()}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){model?.finish(error.localizedDescription)}
}

final class TerminalModel: NSObject, ObservableObject, Identifiable {
    let id = UUID().uuidString
    let number: Int
    private let send: (Message)->Void
    private let bridge = TerminalBridge()
    private(set) var web: WKWebView!
    private var pending = Data()
    private var loaded = false
    private var writing = false
    private var disposed = false
    private var scheduled = false
    @Published private(set) var ended = false
    @Published private(set) var status = "正在打开终端…"
    @Published var title = ""
    @Published var matches = ""
    @Published var cols = 96
    @Published var rows = 26
    var fontSize: Int { let n = UserDefaults.standard.integer(forKey:"terminalFont");return n == 0 ? 14 : min(30,max(10,n)) }
    init(number:Int,send:@escaping (Message)->Void) {
        self.number = number
        self.send = send
        super.init()
        bridge.model = self
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(bridge,name:"harbor")
        web = WKWebView(frame:NSRect(x:0,y:0,width:780,height:320),configuration:config)
        web.navigationDelegate = bridge
        web.setValue(false,forKey:"drawsBackground")
        web.allowsLinkPreview = false
        load()
    }
    private func load() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Terminal",isDirectory:true) else{return}
        web.loadFileURL(folder.appendingPathComponent("index.html"),allowingReadAccessTo:folder)
    }
    func reload() {loaded = false; writing = false;load()}
    func begin(){status = ""}
    func finish(_ info:String){status = info;ended = true}
    func dispose(){
        disposed = true
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName:"harbor")
        pending.removeAll()
    }
    func handle(_ v:Message) {
        guard !disposed else {return}
        let op = v.str("op")
        switch op {
        case "ready":
            loaded = true
            setFont()
            transmitSize(v)
            flush()
            if web.window?.isKeyWindow == true {focus()}
        case "input":
            guard !ended else{return}
            send(["op":"input","id":id,"data":v.str("data")])
        case "resize":transmitSize(v)
        case "title":title = v.str("value").components(separatedBy:.controlCharacters).joined()
        case "results":
            let n = v.num("resultCount")
            matches = n < 0 ? "很多" : "\(max(0,v.num("resultIndex")+1))/\(n)"
        case "paste":paste(v.str("value"))
        case "menu":contextMenu(v.flag("selected"))
        default:break
        }
    }
    private func transmitSize(_ v:Message) {
        cols = max(2,Int(v.num("cols")))
        rows = max(2,Int(v.num("rows")))
        if !ended {send(["op":"resize","id":id,"cols":cols,"rows":rows])}
    }
    func write(_ data:String) {
        guard !disposed,let bytes = Data(base64Encoded:data) else{return}
        pending.append(bytes)
        if !scheduled && loaded && !writing {
            scheduled = true
            DispatchQueue.main.async { [weak self] in self?.scheduled = false;self?.flush() }
        }
    }
    private func flush(){
        guard !writing, !disposed, loaded, !pending.isEmpty else {return}
        writing = true
        let length = min(pending.count,192*1024)
        let block = pending.prefix(length).base64EncodedString()
        pending.removeFirst(length)
        web.callAsyncJavaScript("return await window.harbor.write(block)",arguments:["block":block],in:nil,in:.page) { [weak self] result in
            guard let self,!self.disposed else {return}
            self.writing = false
            self.send(["op":"ack","id":self.id,"bytes":length])
            if case let .failure(error) = result {self.status = error.localizedDescription}
            self.flush()
        }
    }
    func focus(){
        guard loaded,!disposed,let window = web.window else{return}
        window.makeFirstResponder(web)
        web.evaluateJavaScript("window.harbor.focus()")
    }
    func setFont(){
        guard loaded,!disposed else{return}
        web.evaluateJavaScript("window.harbor.resize(\(fontSize))")
    }
    func find(_ query:String,previous:Bool = false) {
        guard loaded,!disposed else{return}
        if query.isEmpty {matches = ""}
        web.callAsyncJavaScript("return window.harbor.find(q,p)",arguments:["q":query,"p":previous],in:nil,in:.page,completionHandler:nil)
    }
    func paste(_ text:String){
        guard loaded,!disposed,!ended,!text.isEmpty else{return}
        if text.utf8.count > 4*1024*1024 {NSSound.beep();return}
        if text.contains("\n") || text.contains("\r") || text.contains("\u{1b}") {
            guard confirm("粘贴多行或带控制字符的文本？","其中的命令可能立即在远程服务器上执行。\n\n"+String(text.prefix(340)),button:"粘贴") else{return}
        }
        web.callAsyncJavaScript("window.harbor.paste(value)",arguments:["value":text],in:nil,in:.page,completionHandler:nil)
        focus()
    }
    @objc func pasteClipboard(){ if let text = NSPasteboard.general.string(forType:.string){paste(text)} }
    @objc func copyText(){
        web.evaluateJavaScript("window.harbor.copy()") { value,_ in
            if let text = value as? String,!text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text,forType:.string)
            }
        }
    }
    @objc func selectAll(){web.evaluateJavaScript("window.harbor.all()")}
    @objc func clearScrollback(){web.evaluateJavaScript("window.harbor.clear()");focus()}
    private func contextMenu(_ selected:Bool){
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (label,action) in [("复制",#selector(copyText)),("粘贴",#selector(pasteClipboard)),("全选",#selector(selectAll)),("清除滚动历史",#selector(clearScrollback))] {
            let item = NSMenuItem(title:label,action:action,keyEquivalent:"")
            item.target = self
            if label == "复制" {item.isEnabled = selected}
            menu.addItem(item)
        }
        menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
    }
    var focused: Bool {
        guard let view = web.window?.firstResponder as? NSView else{return false}
        return view === web || view.isDescendant(of:web)
    }
}

struct TerminalSurface: NSViewRepresentable {
    let tab:TerminalModel
    func makeNSView(context:Context) -> WKWebView {tab.web}
    func updateNSView(_ view:WKWebView,context:Context) {}
}
