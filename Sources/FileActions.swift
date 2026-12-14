import AppKit
import SwiftUI

func askName(title:String,initial:String,button:String)->String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.addButton(withTitle:button)
    alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
    let input = NSTextField(frame:NSRect(x:0,y:0,width:328,height:27))
    input.stringValue = initial
    input.font = NSFont.systemFont(ofSize:14)
    alert.accessoryView = input
    alert.window.initialFirstResponder = input
    input.selectText(nil)
    guard alert.runModal() == .alertFirstButtonReturn else{return nil}
    return input.stringValue
}

extension DirectoryModel {
    func focus() {
        if session?.focusedRemote != remote {session?.focusedRemote = remote}
    }
    func activate(_ file:FileItem) {
        let target = path.appending(file.name)
        if file.folder || file.link {go(target)}
        else if remote {session?.transfer(self,paths:[target])}
        else {NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:target)])}
    }
    func copyPath(){
        let values = selectedPaths
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(values.isEmpty ? path : values.joined(separator:"\n"),forType:.string)
        session?.app?.notify("已复制路径")
    }
    func showInFinder() {
        guard !remote else{return}
        if selectedPaths.isEmpty {NSWorkspace.shared.open(URL(fileURLWithPath:path,isDirectory:true))}
        else {NSWorkspace.shared.activateFileViewerSelecting(selectedPaths.map {URL(fileURLWithPath:$0)})}
    }
    func changeDirectoryInTerminal() {
        guard remote,let session,session.canShell else{return}
        let folder = selected.count == 1 && selected.first?.folder == true ? selectedPaths[0]:path
        session.select(.split)
        let quoted = "'" + folder.replacingOccurrences(of:"'",with:"'\\''") + "'"
        session.terminal?.paste("cd -- "+quoted)
        session.app?.notify("已填入 cd 命令，按回车执行")
    }
    func remoteAction(_ request:Message) {
        session?.request(request){[weak self] reply in
            guard let self else{return}
            if reply.str("event") == "error" {self.session?.app?.notify(reply.str("message"))}
            else {self.refresh()}
        }
    }
    func newFolder() {
        guard let name = askName(title:"在\(remote ? "远程":"本机")新建文件夹",initial:"新建文件夹",button:"新建") else{return}
        guard name.validFileName else {session?.app?.notify("文件夹名称无效。");return}
        let target = path.appending(name)
        if remote {remoteAction(["op":"mkdir","path":target])}
        else {
            do {try FileManager.default.createDirectory(atPath:target,withIntermediateDirectories:false);refresh()}
            catch {session?.app?.notify(error.localizedDescription)}
        }
    }
    func rename() {
        guard selected.count == 1, let item = selected.first else{return}
        guard let name = askName(title:"重命名",initial:item.name,button:"重命名"),name != item.name else{return}
        guard name.validFileName else {session?.app?.notify("请输入有效的名称。");return}
        let from = path.appending(item.name)
        let to = path.appending(name)
        if remote {remoteAction(["op":"rename","path":from,"to":to])}
        else {
            do {try FileManager.default.moveItem(atPath:from,toPath:to);refresh()}
            catch {session?.app?.notify(error.localizedDescription)}
        }
    }
    func delete() {
        let items = selected
        guard !items.isEmpty else{return}
        let label = items.count == 1 ? "“\(items[0].name)”":"选中的 \(items.count) 项"
        let detail = remote ? "将从 \(session?.profile.name ?? "服务器") 永久删除。只允许删除文件、链接和空文件夹，操作无法撤销。" : "这些本机项目将被移到废纸篓。"
        guard confirm(remote ? "永久删除\(label)？":"将\(label)移到废纸篓？",detail,button:remote ? "永久删除":"移到废纸篓",destructive:true) else{return}
        let base = path
        if remote {
            var pending = items.count
            var failed:[String] = []
            for item in items {
                session?.request(["op":"delete","path":base.appending(item.name),"isDir":item.folder && !item.link]) { [weak self] v in
                    pending -= 1
                    if v.str("event") == "error" {failed.append(item.name+" · "+v.str("message"))}
                    if pending == 0 {
                        self?.refresh()
                        if let first = failed.first {self?.session?.app?.notify("\(failed.count) 项未能删除。\(first)")}
                    }
                }
            }
        } else {
            do {
                for v in items {try FileManager.default.trashItem(at:URL(fileURLWithPath:base.appending(v.name)),resultingItemURL:nil)}
            } catch {session?.app?.notify(error.localizedDescription)}
            refresh()
        }
    }
    func preview() {
        guard remote,let session,selected.count == 1,let item = selected.first else{return}
        if item.folder || item.link {go(path.appending(item.name));return}
        guard item.bytesCount <= 2*1024*1024 else {session.app?.notify("请选择 2 MB 以内的文本文件。");return}
        session.request(["op":"readText","path":path.appending(item.name)]) {[weak session] result in
            guard let session,let app = session.app else{return}
            guard result.str("event") == "text" else {app.notify(result.str("message"));return}
            guard app.sheet == nil, app.active === session else {return}
            app.edit = RemoteDocument(session:session,result:result)
            app.sheet = .editor
        }
    }
    func chooseUpload() {
        guard !remote,let session else{return}
        let panel = NSOpenPanel()
        panel.title = "上传到 \(session.profile.name) · \(session.remote.path)"
        panel.prompt = "上传"
        panel.directoryURL = URL(fileURLWithPath:path)
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.showsHiddenFiles = showHidden
        if panel.runModal() == .OK {session.transfer(self,paths:panel.urls.map(\.path))}
    }
    func downloadElsewhere() {
        guard remote,let session,!selection.isEmpty else{return}
        if let dir = choosePath(title:"选择保存位置",initial:URL(fileURLWithPath:session.local.path),folder:true){
            session.transfer(self,destination:dir.path)
        }
    }
}
