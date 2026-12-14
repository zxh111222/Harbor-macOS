import Foundation
import AppKit
import CryptoKit
import Security

typealias Message = [String:Any]

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var expanded: String { (self as NSString).expandingTildeInPath }
    var shortPath: String { (self as NSString).abbreviatingWithTildeInPath }
    var fileName: String { (self as NSString).lastPathComponent }
    var parent: String { self == "/" ? "/" : (self as NSString).deletingLastPathComponent }
    var cleanPath: String {
        var stack = [String]()
        for part in split(separator: "/") {
            if part == ".." { if !stack.isEmpty { stack.removeLast() } }
            else if part != "." { stack.append(String(part)) }
        }
        return "/" + stack.joined(separator: "/")
    }
    func appending(_ name: String) -> String { self == "/" ? "/" + name : self + "/" + name }
    var validFileName: Bool {
        !isEmpty && self != "." && self != ".." && rangeOfCharacter(from: CharacterSet(charactersIn:"/\r\n\0")) == nil
    }
    var localizedFailure: NSError { NSError(domain: "Harbor", code: 1, userInfo: [NSLocalizedDescriptionKey: self]) }
}

enum Service: String, Codable, CaseIterable, Identifiable {
    case ssh, sftp, ftps, ftp
    var id: String { rawValue }
    var label: String { self == .ssh ? "SSH + SFTP" : rawValue.uppercased() }
    var isSSH: Bool { self == .ssh || self == .sftp }
    var port: Int { isSSH ? 22 : 21 }
    var symbol: String {
        switch self {
        case .ssh: return "terminal"
        case .sftp: return "lock.doc"
        case .ftps: return "lock.shield"
        case .ftp: return "folder"
        }
    }
    var summary: String {
        switch self {
        case .ssh: return "终端与文件传输"
        case .sftp: return "SSH 文件传输"
        case .ftps: return "TLS 加密传输"
        case .ftp: return "明文文件传输"
        }
    }
}

enum Login: String, Codable, CaseIterable, Identifiable {
    case key, password, agent, interactive
    var id: String { rawValue }
    var title: String {
        switch self {
        case .key: return "私钥文件"
        case .password: return "密码"
        case .agent: return "SSH Agent"
        case .interactive: return "交互验证"
        }
    }
    var symbol: String {
        switch self {
        case .key: return "key"
        case .password: return "lock"
        case .agent: return "person.badge.key"
        case .interactive: return "ellipsis.message"
        }
    }
    var usesSecret: Bool { self == .password || self == .key }
}

struct Profile: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var host = ""
    var port = 22
    var user = ""
    var service = Service.ssh
    var login = Login.key
    var keyPath = ""
    var remoteDir = ""
    var localDir = ""
    var implicit = false
    var caPath = ""
    var favorite = false
    var remember = false
    var lastUsed: Date?
    var name: String { title.trimmed.isEmpty ? host : title.trimmed }
    var hostLabel: String { host.contains(":") ? "[\(host)]" : host }
    var address: String { "\(user)@\(hostLabel):\(port)" }
    var pinID: String { "\(hostLabel.lowercased()):\(port)" }
    var credentialID: String {
        let scope = [id.uuidString,service.rawValue,user,host.lowercased(),String(port),login.rawValue,login == .key ? keyPath.expanded : "",service == .ftps ? caPath.expanded : ""].joined(separator:"\u{0}")
        return SHA256.hash(data:Data(scope.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    func loginPayload(secret: String, pin: String?) -> Message {
        ["protocol":service.rawValue,"host":host,"port":port,"user":user,"auth":login.rawValue,
         "keyPath":keyPath.expanded,"secret":secret,"implicit":implicit,"caPath":caPath.expanded,"pin":pin ?? ""]
    }
}

struct Draft {
    var profile = Profile()
    var port = "22"
    var secret = ""
    var keep = true
    var showAdvanced = false
    var error = ""
    var existingCredential: String?
    var hasStoredSecret: Bool { existingCredential != nil && existingCredential == profile.credentialID }
    init(_ p: Profile = Profile(), keep: Bool = true) {
        profile = p
        self.keep = keep
        port = String(p.port)
        existingCredential = p.remember ? p.credentialID : nil
        showAdvanced = !p.localDir.isEmpty || !p.remoteDir.isEmpty || !p.caPath.isEmpty
    }
    mutating func setService(_ s: Service) {
        guard s != profile.service else { return }
        let old = profile.service
        if port == String(old.port) || port == "990" || port.isEmpty { port = String(s.port) }
        profile.service = s
        profile.implicit = false
        if !s.isSSH { profile.login = .password }
        else if !old.isSSH { profile.login = .key }
        if !old.isSSH || !s.isSSH { secret = ""; profile.remember = false }
        error = ""
    }
    mutating func parseAddress() {
        let value = profile.host.trimmed
        guard !value.isEmpty else { return }
        let hasScheme = value.contains("://")
        guard hasScheme || value.contains("@") || value.hasPrefix("[") || value.filter({$0 == ":"}).count == 1 else {
            profile.host = value
            return
        }
        let raw = hasScheme ? value : "\(profile.service.rawValue)://\(value)"
        guard let parts = URLComponents(string:raw), let host = parts.host, !host.isEmpty, parts.password == nil else { return }
        if let s = Service(rawValue: parts.scheme?.lowercased() ?? "") { setService(s) }
        if let u = parts.user, !u.isEmpty { profile.user = u }
        if let p = parts.port { port = String(p) }
        profile.host = host.trimmingCharacters(in: CharacterSet(charactersIn:"[]"))
        if parts.path.hasPrefix("/") && parts.path != "/" { profile.remoteDir = parts.path; showAdvanced = true }
    }
    mutating func validate() throws -> Profile {
        parseAddress()
        var p = profile
        p.host = p.host.trimmed
        p.user = p.user.trimmed
        p.title = p.title.trimmed
        guard !p.host.isEmpty, p.host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !p.host.contains("/"), !p.host.contains("@"), !p.host.contains("://") else {
            throw "请输入主机名或 IP 地址，地址中请勿包含密码。".localizedFailure
        }
        guard let n = Int(port), (1...65535).contains(n) else { throw "端口号应在 1 到 65535 之间。".localizedFailure }
        p.port = n
        guard !p.user.isEmpty else { throw "请填写远程用户名。使用私钥登录时也需要用户名。".localizedFailure }
        if !p.service.isSSH { p.login = .password }
        if p.login == .key {
            guard !p.keyPath.trimmed.isEmpty else { throw "请选择私钥文件，或切换到其他认证方式。".localizedFailure }
            guard !p.keyPath.hasSuffix(".pub") else { throw "所选文件是公钥，请选择不带 .pub 后缀的私钥。".localizedFailure }
            guard FileManager.default.isReadableFile(atPath:p.keyPath.expanded) else {
                throw "无法读取私钥。请重新选择有权限访问的文件。".localizedFailure
            }
        }
        if !keep || !p.login.usesSecret { p.remember = false }
        if p.login != .key { p.keyPath = "" }
        if p.service != .ftps { p.caPath = ""; p.implicit = false }
        p.localDir = p.localDir.trimmed
        p.remoteDir = p.remoteDir.trimmed
        if !p.localDir.isEmpty && !p.localDir.expanded.hasPrefix("/") { throw "本地目录请使用绝对路径或 ~。".localizedFailure }
        profile = p
        return p
    }
}

struct ServerData: Codable {
    var profiles: [Profile] = []
    var pins: [String:String] = [:]
    var locations: [String:[String]]?
}

struct Storage {
    static var directory: URL {
        #if HARBOR_TEST
        if let path = ProcessInfo.processInfo.environment["HARBOR_TEST_HOME"] { return URL(fileURLWithPath:path) }
        #endif
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("HarborSSH",isDirectory:true)
    }
    static var file: URL { directory.appendingPathComponent("servers.json") }
    static func load() throws -> ServerData {
        guard FileManager.default.fileExists(atPath:file.path) else { return ServerData() }
        return try JSONDecoder().decode(ServerData.self, from:Data(contentsOf:file))
    }
    static func save(_ value: ServerData) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        try encoder.encode(value).write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}

enum Keychain {
    static func query(_ id: String) -> Message {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"app.harbor.ssh.credentials.v1",
         kSecAttrAccount as String:id]
    }
    static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            let error = SecCopyErrorMessageString(status,nil) as String? ?? "错误 \(status)"
            throw "访问钥匙串失败。\(error)".localizedFailure
        }
    }
    static func read(_ id:String) throws -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result:CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary,&result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (result as? Data).flatMap { String(data:$0,encoding:.utf8) }
    }
    static func put(_ value:String, for p: Profile) throws {
        var q = query(p.credentialID)
        let fields: Message = [kSecValueData as String:Data(value.utf8),kSecAttrLabel as String:"Harbor · \(p.address)"]
        let status = SecItemUpdate(q as CFDictionary,fields as CFDictionary)
        if status == errSecItemNotFound {
            q.merge(fields) { _,new in new }
            try check(SecItemAdd(q as CFDictionary,nil))
        } else { try check(status) }
    }
    static func remove(_ id:String) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
