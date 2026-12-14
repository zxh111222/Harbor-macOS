import Foundation

// Parse directives as data only. Never invoke ssh -G, Match exec, ProxyCommand,
// shell interpolation or external commands from an imported configuration.
struct SSHConfig {
    struct Item: Identifiable {
        var profile: Profile
        var note: String
        var id: UUID { profile.id }
    }
    private static func parts(_ line: Substring) -> [String] {
        var words:[String] = []
        var quote:Character?
        var escaped = false
        var word = ""
        for ch in line {
            if escaped { word.append(ch); escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if let q = quote {
                if q == ch { quote = nil } else { word.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "#" {
                break
            } else if ch.isWhitespace || (ch == "=" && words.isEmpty) {
                if !word.isEmpty { words.append(word); word = "" }
            } else { word.append(ch) }
        }
        if !word.isEmpty { words.append(word) }
        if words.count > 1 && words[1] == "=" { words.remove(at:1) }
        return words
    }

    static func parse(_ text: String) -> [Item] {
        let lines = text.split(whereSeparator:\.isNewline).map(parts).filter { $0.count>1 }
        var aliases:[String] = []
        for row in lines where row[0].lowercased() == "host" {
            for a in row.dropFirst() where a.rangeOfCharacter(from:CharacterSet(charactersIn:"!*?%")) == nil {
                if !aliases.contains(a) { aliases.append(a) }
            }
        }
        return aliases.map { alias in
            var fields:[String:String] = [:]
            var applies = true
            for row in lines {
                let key = row[0].lowercased()
                if key == "host" {
                    var positive = false
                    var negative = false
                    for raw in row.dropFirst() {
                        let pattern = raw.hasPrefix("!") ? String(raw.dropFirst()) : raw
                        if fnmatch(pattern.lowercased(),alias.lowercased(),0) == 0 {
                            if raw.hasPrefix("!") { negative = true } else { positive = true }
                        }
                    }
                    applies = positive && !negative
                } else if key == "match" { applies = false }
                else if applies && fields[key] == nil { fields[key] = row[1] }
            }
            var p = Profile()
            p.title = alias
            p.host = (fields["hostname"] ?? alias).replacingOccurrences(of:"%h",with:alias)
            p.port = Int(fields["port"] ?? "") ?? 22
            p.user = fields["user"] ?? NSUserName()
            if let path = fields["identityfile"], path != "none" {
                p.keyPath = path.replacingOccurrences(of:"%d",with:NSHomeDirectory())
                    .replacingOccurrences(of:"%u",with:NSUserName()).replacingOccurrences(of:"%h",with:p.host)
                    .replacingOccurrences(of:"%r",with:p.user).replacingOccurrences(of:"%p",with:String(p.port))
                p.login = .key
            } else { p.login = .agent }
            let proxy = fields["proxycommand"] ?? fields["proxyjump"] ?? "none"
            return Item(profile:p,note:proxy == "none" ? "" : "包含代理或跳板设置，导入后只会直连。")
        }
    }
}
