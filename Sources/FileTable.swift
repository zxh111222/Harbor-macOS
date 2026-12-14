import AppKit
import SwiftUI

private let remoteType = NSPasteboard.PasteboardType("app.harbor.remote-item")
enum TableLayout {
    static func dateWidth(_ width:CGFloat) -> CGFloat {width < 344 ? 0 : (width<475 ? 84:121)}
    static func sizeWidth(_ width:CGFloat) -> CGFloat {width < 225 ? 0 : 77}
}
private final class FileCell:NSTableCellView {
    let icon = NSImageView()
    let nameLabel = NSTextField(labelWithString:"")
    let sizeLabel = NSTextField(labelWithString:"")
    let dateLabel = NSTextField(labelWithString:"")
    static let stamp:DateFormatter = {
        let f = DateFormatter();f.dateFormat = "yyyy/MM/dd HH:mm";return f
    }()
    static let brief:DateFormatter = {
        let f = DateFormatter();f.dateFormat = "MM/dd HH:mm";return f
    }()
    var item: FileItem?
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect)
        addSubview(icon)
        imageView = icon
        textField = nameLabel
        for label in [nameLabel,sizeLabel,dateLabel] {
            label.isBezeled = false
            label.drawsBackground = false
            label.lineBreakMode = .byTruncatingMiddle
            label.alignment = label === nameLabel ? .left:.right
            label.font = label === nameLabel ? .systemFont(ofSize:13) : .monospacedDigitSystemFont(ofSize:11,weight:.regular)
            addSubview(label)
        }
    }
    required init?(coder:NSCoder){fatalError()}
    func set(_ item:FileItem) {
        self.item = item
        let config = NSImage.SymbolConfiguration(pointSize:item.folder ? 16:14,weight:.medium)
        icon.image = NSImage(systemSymbolName:item.symbol,accessibilityDescription:item.folder ? "文件夹":nil)?.withSymbolConfiguration(config)
        nameLabel.stringValue = item.name
        sizeLabel.stringValue = item.sizeLabel
        toolTip = [item.name,item.sizeLabel,item.mode,item.date.map(Self.stamp.string) ?? ""].filter{!$0.isEmpty}.joined(separator:"   ")
        setAccessibilityLabel(item.name)
        updateColor()
        needsLayout = true
    }
    override var backgroundStyle:NSView.BackgroundStyle {didSet {updateColor()}}
    private func updateColor(){
        let selected = backgroundStyle == .emphasized
        icon.contentTintColor = selected ? .white : item?.tint
        nameLabel.textColor = selected ? .white : .labelColor
        sizeLabel.textColor = selected ? .white : .secondaryLabelColor
        dateLabel.textColor = selected ? .white : .secondaryLabelColor
    }
    override func layout(){
        super.layout()
        let w = bounds.width, h = bounds.height
        let dw = TableLayout.dateWidth(w), sw = TableLayout.sizeWidth(w)
        let y = ((h-18)/2).rounded()
        icon.frame = NSRect(x:12,y:y,width:20,height:18)
        nameLabel.frame = NSRect(x:38,y:y,width:max(5,w-46-sw-dw),height:18)
        sizeLabel.frame = NSRect(x:w-sw-dw-7,y:y+1,width:sw,height:16)
        dateLabel.frame = NSRect(x:w-dw-8,y:y+1,width:dw,height:16)
        sizeLabel.isHidden = sw==0
        dateLabel.isHidden = dw==0
        dateLabel.stringValue = item?.date.map { (dw>100 ? Self.stamp:Self.brief).string(from:$0) } ?? "—"
    }
}
private final class HarborTable:NSTableView {
    weak var model:DirectoryModel?
    var actions:[()->Void] = []
    override func becomeFirstResponder()->Bool {
        let ok = super.becomeFirstResponder()
        if ok {model?.focus()}
        return ok
    }
    override func keyDown(with event:NSEvent){
        guard let model else{return}
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 126 where command:model.go(model.path.parent)
        case 125 where command:if let f = model.selected.first {model.activate(f)}
        case 36,76:if model.selected.count == 1 {model.rename()}
        case 51,117:if command {model.delete()} else {super.keyDown(with:event)}
        case 49:if model.remote {model.preview()} else {model.showInFinder()}
        case 15 where command:model.refresh()
        case 8 where command:model.copyPath()
        default:super.keyDown(with:event)
        }
    }
    override func menu(for event:NSEvent)->NSMenu? {
        guard let m = model else{return nil}
        let hit = row(at:convert(event.locationInWindow,from:nil))
        if hit<0 {deselectAll(nil)}
        else if !selectedRowIndexes.contains(hit){selectRowIndexes(IndexSet(integer:hit),byExtendingSelection:false)}
        window?.makeFirstResponder(self)
        m.focus()
        let menu = NSMenu()
        actions = []
        func add(_ name:String,_ symbol:String,_ action:@escaping ()->Void) {
            let item = NSMenuItem(title:name,action:#selector(performAction(_:)),keyEquivalent:"")
            item.tag = actions.count
            item.target = self
            item.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
            actions.append(action)
            menu.addItem(item)
        }
        let selected = m.selected
        if !selected.isEmpty {
            if selected.count==1,let first = selected.first,first.folder || first.link {
                add("打开","folder"){m.activate(first)}
            }
            add(m.remote ? "下载到本机":"上传到服务器",m.remote ? "arrow.down.circle":"arrow.up.circle") {m.session?.transfer(m)}
            if m.remote {
                add("下载到…","folder.badge.plus"){m.downloadElsewhere()}
                if selected.count==1 && selected[0].folder == false && !selected[0].link {
                    add("预览与编辑文本…","doc.text"){m.preview()}
                }
            } else {add("在访达中显示","magnifyingglass"){m.showInFinder()}}
            menu.addItem(.separator())
            if selected.count == 1 {add("重命名…","pencil"){m.rename()}}
            add(m.remote ? "永久删除…":"移到废纸篓…","trash"){m.delete()}
            menu.addItem(.separator())
        }
        add("复制路径","doc.on.doc"){m.copyPath()}
        if m.remote && m.session?.canShell == true {add("将 cd 命令填入终端","terminal"){m.changeDirectoryInTerminal()}}
        add("新建文件夹…","folder.badge.plus"){m.newFolder()}
        add("刷新","arrow.clockwise"){m.refresh()}
        add(m.showHidden ? "隐藏点文件":"显示隐藏文件",m.showHidden ? "eye.slash":"eye"){m.showHidden.toggle()}
        return menu
    }
    @objc func performAction(_ sender:NSMenuItem) {
        if actions.indices.contains(sender.tag){actions[sender.tag]()}
        actions = []
    }
}
struct FileTable:NSViewRepresentable {
    @ObservedObject var model:DirectoryModel
    class Coordinator:NSObject,NSTableViewDelegate,NSTableViewDataSource {
        var model:DirectoryModel
        var rows:[FileItem] = []
        var revision = -1
        var path = ""
        var updating = false
        init(model:DirectoryModel){self.model = model}
        func numberOfRows(in tableView:NSTableView)->Int {rows.count}
        func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
            guard rows.indices.contains(row) else{return nil}
            let ident = NSUserInterfaceItemIdentifier("entry")
            let cell = tableView.makeView(withIdentifier:ident,owner:nil) as? FileCell ?? FileCell(frame:.zero)
            cell.identifier = ident
            cell.set(rows[row])
            return cell
        }
        func tableViewSelectionDidChange(_ notification:Notification) {
            guard !updating,let tv = notification.object as? NSTableView else{return}
            let names:Set<String> = Set(tv.selectedRowIndexes.compactMap {rows.indices.contains($0) ? rows[$0].name:nil})
            if names != model.selection {model.selection = names}
            model.focus()
        }
        @objc func open(_ tv:NSTableView) {
            guard rows.indices.contains(tv.clickedRow) else{return}
            model.activate(rows[tv.clickedRow])
        }
        func tableView(_ tableView:NSTableView,pasteboardWriterForRow row:Int)->NSPasteboardWriting? {
            guard rows.indices.contains(row),let session = model.session else{return nil}
            let f = rows[row]
            let src = model.path.appending(f.name)
            if !model.remote {return NSURL(fileURLWithPath:src)}
            let item = NSPasteboardItem()
            item.setPropertyList(["session":session.id.uuidString,"path":src],forType:remoteType)
            return item
        }
        func tableView(_ tv:NSTableView,validateDrop info:NSDraggingInfo,proposedRow row:Int,proposedDropOperation op:NSTableView.DropOperation)->NSDragOperation {
            guard !model.busy,model.message.isEmpty,info.draggingPasteboard.availableType(from:[model.remote ? .fileURL:remoteType]) != nil else{return []}
            if rows.indices.contains(row) && rows[row].folder && !rows[row].link && op == .on {tv.setDropRow(row,dropOperation:.on)}
            else {tv.setDropRow(-1,dropOperation:.on)}
            return .copy
        }
        func tableView(_ tv:NSTableView,acceptDrop info:NSDraggingInfo,row:Int,dropOperation op:NSTableView.DropOperation)->Bool {
            guard let session = model.session,session.connected else{return false}
            let target = rows.indices.contains(row) && rows[row].folder && op == .on ? model.path.appending(rows[row].name):model.path
            if model.remote {
                guard let urls = info.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!urls.isEmpty else{return false}
                session.transfer(session.local,paths:urls.map(\.path),destination:target)
            } else {
                let paths = info.draggingPasteboard.pasteboardItems?.compactMap { item -> String? in
                    guard let r = item.propertyList(forType:remoteType) as? [String:String],r["session"] == session.id.uuidString else{return nil}
                    return r["path"]
                } ?? []
                guard !paths.isEmpty else{return false}
                session.transfer(session.remote,paths:paths,destination:target)
            }
            return true
        }
    }
    func makeCoordinator() -> Coordinator {Coordinator(model:model)}
    func makeNSView(context:Context)->NSScrollView {
        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.hasHorizontalScroller = false
        sv.borderType = .noBorder
        let table = HarborTable()
        table.model = model
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 29
        table.intercellSpacing = NSSize(width:0,height:1)
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.headerView = nil
        table.focusRingType = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        let col = NSTableColumn(identifier:NSUserInterfaceItemIdentifier("row"))
        col.minWidth = 100
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.open(_:))
        table.setAccessibilityLabel(model.remote ? "远程文件列表":"本机文件列表")
        table.registerForDraggedTypes([model.remote ? .fileURL:remoteType])
        table.setDraggingSourceOperationMask(.copy,forLocal:true)
        table.setDraggingSourceOperationMask(model.remote ? []:.copy,forLocal:false)
        sv.documentView = table
        return sv
    }
    func updateNSView(_ sv:NSScrollView,context:Context){
        guard let table = sv.documentView as? HarborTable else{return}
        let c = context.coordinator
        c.updating = true
        defer {c.updating = false}
        if c.revision != model.revision || c.model !== model {
            let changedPath = c.path != model.path
            c.revision = model.revision
            c.path = model.path
            c.model = model
            table.model = model
            c.rows = model.rows
            table.reloadData()
            if changedPath {table.scroll(.zero)}
        }
        let selection = IndexSet(c.rows.indices.filter{model.selection.contains(c.rows[$0].name)})
        if table.selectedRowIndexes != selection {table.selectRowIndexes(selection,byExtendingSelection:false)}
    }
}
