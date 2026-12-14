import AppKit
import SwiftUI

final class RemoteDocument: ObservableObject {
    weak var session: Session?
    var name: String {path.fileName}
    let path: String
    private var revision: String
    @Published var original: String
    @Published var text: String
    @Published var saving = false
    @Published var error = ""
    var dirty:Bool {original.utf8.elementsEqual(text.utf8) == false}
    init(session:Session, result:Message) {
        self.session = session
        path = result.str("path")
        revision = result.str("revision")
        original = result.str("data")
        text = result.str("data")
    }
    func save() {
        guard !saving,dirty else{return}
        guard let session,session.connected else {error = "已断开连接，请复制文本后重新连接。";return}
        guard text.utf8.count <= 2*1024*1024 else {error = "文件超过 2 MB。";return}
        let content = text
        saving = true
        error = ""
        session.request(["op":"saveText","path":path,"data":content,"revision":revision]) { [weak self] v in
            guard let self else{return}
            self.saving = false
            if v.str("event") == "saved" {
                self.revision = v.str("revision")
                self.original = content
                self.session?.remote.refresh()
            } else {self.error = v.str("message")}
        }
    }
}
