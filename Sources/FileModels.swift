import Foundation
import AppKit
import Combine

func bytes(_ value:Int64) -> String {
    if value < 0 {return "—"}
    if value == 0 {return "0 B"}
    return ByteCountFormatter.string(fromByteCount:value,countStyle:.file)
}

struct FileItem: Identifiable, Hashable {
    let name: String
    var folder: Bool
    var bytesCount: Int64
    var date: Date?
    var link: Bool
    var special: Bool
    var mode: String
    var id: String {name}
    var hidden: Bool {name.hasPrefix(".")}
    var sizeLabel: String {folder || link ? "—" : bytes(bytesCount)}
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }
    var symbol: String {
        if link {return "link"}
        if folder {return "folder.fill"}
        switch fileExtension {
        case "pdf":return "doc.richtext.fill"
        case "png","jpg","jpeg","heic","tif","tiff","webp","gif","svg","avif":return "photo.fill"
        case "zip","gz","bz2","xz","tar","rar","7z","dmg","zst":return "doc.zipper"
        case "swift","js","html","java","jsx","go","rs","py","sh","tsx","ts","css","php","vue","rb","c","cpp","yaml","yml","xml","toml","json","conf","ini": return "chevron.left.forwardslash.chevron.right"
        case "mp4","mov","m4v","mkv","webm","avi":return "film"
        case "m4a","mp3","wav","flac","aac","ogg":return "music.note"
        case "md","txt","rtf","log","doc","docx":return "doc.text.fill"
        default:return "doc.fill"
        }
    }
    var tint: NSColor {
        switch symbol {
        case "folder.fill":return NSColor(calibratedRed:0.21,green:0.62,blue:0.94,alpha:1)
        case "doc.zipper":return .systemOrange
        case "photo.fill":return .systemPurple
        case "chevron.left.forwardslash.chevron.right":return .systemTeal
        case "doc.richtext.fill":return .systemRed
        case "film","music.note":return .systemPink
        default:return .secondaryLabelColor
        }
    }
    init(_ row: Message) {
        name = row.str("Name")
        folder = row.flag("Folder")
        link = row.flag("Link")
        special = row.flag("Special")
        mode = row.str("Mode")
        bytesCount = row.num("Size")
        date = row.num("Modified")>0 ? Date(timeIntervalSince1970:Double(row.num("Modified"))) : nil
    }
    init(_ url:URL, _ v: URLResourceValues?) {
        name = url.lastPathComponent
        folder = v?.isDirectory ?? false
        link = v?.isSymbolicLink ?? false
        special = !folder && !link && v?.isRegularFile == false
        bytesCount = Int64(v?.fileSize ?? 0)
        date = v?.contentModificationDate
        mode = ""
    }
}

enum OrderBy: String,CaseIterable {
    case name = "名称", size = "大小", time = "修改日期"
}
final class DirectoryModel: ObservableObject {
    let remote: Bool
    weak var session: Session?
    @Published private(set) var rows: [FileItem] = []
    @Published var selection: Set<String> = []
    @Published var path = "/"
    @Published var busy = false
    @Published var message = ""
    @Published var filter = "" { didSet { rebuild() } }
    @Published var showHidden = false { didSet { rebuild() } }
    @Published var order = OrderBy.name { didSet { rebuild() } }
    @Published var ascending = true { didSet { rebuild() } }
    private(set) var previous: [String] = []
    private(set) var next: [String] = []
    private var all: [FileItem] = []
    private var token = ""
    private var target = ""
    private var navigation = 0
    var home: String
    var selected: [FileItem] {rows.filter {selection.contains($0.name)}}
    var totalCount:Int {all.count}
    var selectedPaths: [String] {selected.map {path.appending($0.name)}}
    var revision = 0
    init(remote: Bool) {
        self.remote = remote
        home = remote ? "/" : NSHomeDirectory()
        showHidden = UserDefaults.standard.bool(forKey:"showHidden")
    }
    func rebuild() {
        var values = all.filter { (showHidden || !$0.hidden) && (filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)) }
        values.sort { a,b in
            if a.folder != b.folder { return a.folder }
            let ar = ascending ? a : b
            let br = ascending ? b : a
            if order == .size && ar.bytesCount != br.bytesCount { return ar.bytesCount < br.bytesCount }
            if order == .time && ar.date != br.date { return (ar.date ?? .distantPast) < (br.date ?? .distantPast) }
            return ar.name.localizedStandardCompare(br.name) == .orderedAscending
        }
        revision += 1
        rows = values
        selection.formIntersection(values.map(\.name))
    }
    func resolved(_ raw:String) -> String {
        if raw == "~" {return home}
        if raw.hasPrefix("~/") {return home.appending(String(raw.dropFirst(2))).cleanPath}
        return (raw.hasPrefix("/") ? raw : path.appending(raw)).cleanPath
    }
    func go(_ raw: String, navigation: Int = 0) {
        guard let session else {return}
        let resolved = resolved(raw)
        self.navigation = navigation
        target = resolved
        busy = true
        message = ""
        let id = UUID().uuidString
        token = id
        if remote {
            guard session.connected && session.hasFiles else {busy = false;message = "远程文件服务不可用。";return}
            session.request(["op":"list","id":id,"path":resolved]) { [weak self] result in
                guard let self, self.token == id else {return}
                if result.str("event") == "list" {
                    let items = (result["entries"] as? [Message] ?? []).map(FileItem.init)
                    self.finished(items)
                } else {self.failed(result.str("message"))}
            }
        } else {
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                do {
                    let keys: Set<URLResourceKey> = [.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey,.isRegularFileKey]
                    let list = try FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:resolved),includingPropertiesForKeys:Array(keys))
                    let items = list.map {FileItem($0,try? $0.resourceValues(forKeys:keys))}
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.token == id else {return}
                        self.finished(items)
                    }
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.token == id else {return}
                        self.failed(error.localizedDescription)
                    }
                }
            }
        }
    }
    func failed(_ description:String) {
        busy = false
        message = description.isEmpty ? "无法打开目录。" : description
    }
    func finished(_ items:[FileItem]) {
        if path != target || revision == 0 {
            if revision>0 {
                if navigation < 0 {next.append(path); _ = previous.popLast()}
                else if navigation > 0 {previous.append(path);_ = next.popLast()}
                else {previous.append(path);next.removeAll()}
            }
            selection = []
            if !filter.isEmpty {filter = ""}
        }
        path = target
        all = items
        busy = false
        message = ""
        rebuild()
    }
    func back(){ if let v = previous.last {go(v,navigation:-1)} }
    func forward(){ if let v = next.last {go(v,navigation:1)} }
    func refresh(){go(path)}
}

enum TransferState: String {
    case queued = "等待中", preparing = "正在准备", running = "传输中", conflict = "等待确认", cancelling = "取消中"
    case done = "已完成", failed = "失败", cancelled = "已取消", skipped = "已跳过"
    var active: Bool {
        switch self {case .queued,.preparing,.running,.conflict,.cancelling:return true;default:return false}
    }
}
final class Transfer: ObservableObject,Identifiable {
    let id = UUID().uuidString
    let server: String
    let sessionID: UUID
    let upload: Bool
    let source: String
    @Published var destination: String
    @Published var status = TransferState.queued
    @Published var detail = ""
    @Published var done: Int64 = 0
    @Published var total: Int64 = 0
    @Published var speed: Double = 0
    var lastUpdate: Date?
    var lastBytes: Int64 = 0
    var fraction: Double { status == .done ? 1 : total<=0 ? 0 : min(1,Double(done)/Double(total)) }
    var name: String { source.fileName }
    var localFile: String { upload ? source : destination }
    var remoteFile: String { upload ? destination : source }
    var canReplace = false
    var oldSize: Int64 = 0
    init(_ session: Session, upload: Bool, source:String,destination:String) {
        self.server = session.profile.name
        self.sessionID = session.id
        self.upload = upload
        self.source = source
        self.destination = destination
    }
    func progress(_ v: Message) {
        let time = Date()
        if let lastUpdate {
            let delta = time.timeIntervalSince(lastUpdate)
            if delta>0.2 {
                speed = Double(v.num("done")-lastBytes)/delta
                self.lastUpdate = time
                lastBytes = v.num("done")
            }
        } else {lastUpdate = time}
        done = v.num("done")
        total = v.num("total")
        detail = v.str("name")
    }
}
