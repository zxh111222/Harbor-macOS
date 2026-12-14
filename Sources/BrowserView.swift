import SwiftUI

struct BrowserView: View {
    @ObservedObject var session: Session
    var body:some View {
        HStack(spacing:0) {
            FilePane(model:session.local,session:session).frame(maxWidth:.infinity)
            Line(vertical:true)
            FilePane(model:session.remote,session:session).frame(maxWidth:.infinity)
        }.background(Color.mainBG)
    }
}

struct FilePane:View {
    @ObservedObject var model: DirectoryModel
    @ObservedObject var session:Session
    @LocalState var address = ""
    @LocalState var filtering = false
    @FocusState var editingPath: Bool
    @FocusState var editingFilter: Bool
    var remote:Bool {model.remote}
    var enabled:Bool {!model.busy && model.message.isEmpty}
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:4) {
                Image(systemName:remote ? "externaldrive.connected.to.line.below":"desktopcomputer")
                    .font(.system(size:15,weight:.medium)).foregroundStyle(Color.sea)
                    .padding(.trailing,4)
                Text(remote ? "远程":"本机").font(.system(size:14,weight:.semibold)).foregroundStyle(Color.ink).fixedSize()
                if remote {
                    Text(session.profile.service.isSSH ? "SFTP":session.profile.service.label)
                        .font(.system(size:10,weight:.semibold)).foregroundStyle(Color.sea)
                        .padding(.horizontal,6).padding(.vertical,3).background(Color.seaSoft,in:RoundedRectangle(cornerRadius:4)).padding(.leading,2)
                }
                Spacer(minLength:2)
                SmallAction("magnifyingglass","筛选文件",size:13,color:filtering ? .sea:.muted,side:25){
                    filtering.toggle()
                    if filtering {editingFilter = true}else {model.filter = ""}
                }
                SmallAction("folder.badge.plus","新建文件夹",size:14,side:25){model.newFolder()}.disabled(!enabled)
                Menu {
                    if remote {
                        Button("下载到…"){model.downloadElsewhere()}.disabled(model.selection.isEmpty)
                        Button("预览与编辑文本…"){model.preview()}.disabled(model.selection.count != 1 || model.selected.first?.folder == true)
                        if session.canShell {Button("将 cd 命令填入终端"){model.changeDirectoryInTerminal()}}
                    } else {
                        Button("选择上传项目…"){model.chooseUpload()}
                        Button("选择本地目录…"){chooseFolder()}
                        Button("在访达中显示"){model.showInFinder()}
                        Button("前往下载文件夹"){model.go("~/Downloads")}
                    }
                    Divider()
                    Button("复制路径"){model.copyPath()}
                    Button(model.showHidden ? "隐藏点文件":"显示隐藏文件"){model.showHidden.toggle()}
                    Button("重命名…"){model.rename()}.disabled(model.selection.count != 1)
                    Button(remote ? "永久删除…":"移到废纸篓…",role:.destructive){model.delete()}.disabled(model.selection.isEmpty)
                } label: {
                    Image(systemName:"ellipsis.circle").font(.system(size:14,weight:.medium)).foregroundStyle(Color.muted).frame(width:25,height:25)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多文件操作")
                Button {
                    if !remote && model.selection.isEmpty {model.chooseUpload()}
                    else {session.transfer(model)}
                } label:{
                    HStack(spacing:5) {
                        Image(systemName:remote ? "arrow.down":"arrow.up").fontWeight(.semibold)
                        Text(remote ? "下载":"上传").fixedSize()
                    }
                }.buttonStyle(HarborButton(tone:.regular,compact:true))
                    .disabled(!enabled || (remote && model.selection.isEmpty))
                    .padding(.leading,5).help(remote ? "下载所选项目到左侧目录":"上传到右侧目录")
            }.padding(.horizontal,13).frame(height:45)
            HStack(spacing:1){
                SmallAction("chevron.left","后退",size:12,side:22){model.back()}.disabled(model.previous.isEmpty || model.busy)
                SmallAction("chevron.right","前进",size:12,side:22){model.forward()}.disabled(model.next.isEmpty || model.busy)
                SmallAction("arrow.up","上一级  ⌘↑",size:13,side:23){model.go(model.path.parent)}.disabled(model.path == "/" || model.busy)
                SmallAction("house","主目录",size:13,side:25){model.go(model.home)}.disabled(model.busy)
                LocationMenu(model:model)
                HStack(spacing:5){
                    if filtering {
                        TextField("筛选当前文件夹",text:$model.filter).textFieldStyle(.plain).font(.system(size:12.5))
                            .focused($editingFilter).onExitCommand {filtering = false;model.filter = ""}
                        SmallAction("xmark.circle.fill","结束筛选",size:12,side:18){filtering = false;model.filter = ""}
                    } else {
                        ZStack(alignment:.leading){
                        if !editingPath {
                            Text(remote ? model.path : model.path.shortPath).lineLimit(1).truncationMode(.middle)
                                .font(.system(size:12,design:.monospaced)).foregroundStyle(Color.ink)
                                .allowsHitTesting(false)
                        }
                        TextField("路径",text:$address)
                            .textFieldStyle(.plain).font(.system(size:12,design:.monospaced))
                            .opacity(editingPath ? 1:0.02)
                            .focused($editingPath).onSubmit {
                                if !address.isEmpty {model.go(address)}
                                editingPath = false
                                address = model.path
                            }.onExitCommand {address = model.path;editingPath = false}
                            .onChange(of:editingPath) {_,active in
                                if active {model.focus()} else {address = model.path}
                            }.help(model.path)
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle()).onTapGesture{editingPath = true}
                        if !remote {SmallAction("folder","选择本地文件夹",size:12,side:18){chooseFolder()}}
                    }
                }.padding(.horizontal,8).frame(height:27)
                    .background(Color.panelBG,in:RoundedRectangle(cornerRadius:6))
                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(editingPath || filtering ? Color.sea:Color.line))
                    .padding(.horizontal,4)
                SmallAction("arrow.clockwise","刷新",size:13,side:23){model.refresh()}.disabled(model.busy)
            }.padding(.horizontal,8).padding(.bottom,10)
            Line()
            GeometryReader { geo in
                let w = geo.size.width
                let date = TableLayout.dateWidth(w),size = TableLayout.sizeWidth(w)
                HStack(spacing:0) {
                    sortButton(.name).padding(.leading,14).frame(maxWidth:.infinity,alignment:.leading)
                    if size>0 {sortButton(.size).frame(width:size,alignment:.trailing)}
                    if date>0 {sortButton(.time).frame(width:date,alignment:.trailing)}
                }.padding(.trailing,10).frame(height:26)
            }.frame(height:26).background(Color.panelBG)
            Line()
            ZStack {
                FileTable(model:model)
                if model.busy {ProgressView().controlSize(.small).padding(10).background(.regularMaterial,in:RoundedRectangle(cornerRadius:10))}
                else if !model.message.isEmpty {
                    VStack(spacing:8) {
                        InfoLine(text:model.message,symbol:"exclamationmark.triangle",color:.warn).lineLimit(3)
                        HStack {
                            Button("重新加载"){model.refresh()}
                            Button("主目录"){model.go(model.home)}
                        }.controlSize(.small)
                    }.padding(12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:10)).padding(10)
                } else if model.rows.isEmpty {
                    VStack(spacing:7) {
                        Image(systemName:model.filter.isEmpty ? "folder":"magnifyingglass").font(.system(size:22,weight:.light))
                        Text(model.filter.isEmpty ? (remote ? "文件夹为空，可拖入文件上传":"文件夹为空，可从右侧拖入文件") : "没有符合条件的文件")
                            .font(.system(size:12))
                    }.foregroundStyle(Color.muted).allowsHitTesting(false)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            Line()
            HStack(spacing:5) {
                Text("\(model.rows.count) 项")
                if !model.selection.isEmpty { Text("· 已选 \(model.selection.count) 项") }
                Spacer()
                if model.showHidden {Text("显示隐藏项").font(.system(size:11))}
                SmallAction(model.showHidden ? "eye":"eye.slash","切换隐藏文件  ⇧⌘.",size:12,color:model.showHidden ? .sea:.muted,side:22){model.showHidden.toggle()}
            }.font(.system(size:11.5)).foregroundStyle(Color.muted).padding(.horizontal,13).frame(height:26)
        }
        .onAppear {address = model.path}
        .onChange(of:model.path){_,path in address = path}
        .onChange(of:model.filter) {_,v in if v.isEmpty && !editingFilter {filtering = false} }
    }
    func chooseFolder(){
        if let url = choosePath(title:"打开本地文件夹",initial:URL(fileURLWithPath:model.path),folder:true) {model.go(url.path)}
    }
    func sortButton(_ key:OrderBy)->some View {
        Button {
            if model.order == key {model.ascending.toggle()}
            else {model.order = key;model.ascending = key == .name}
        } label:{
            HStack(spacing:4){
                Text(key.rawValue)
                if model.order == key {Image(systemName:model.ascending ? "chevron.up":"chevron.down").font(.system(size:9,weight:.semibold))}
            }.font(.system(size:11.5,weight:.medium)).foregroundStyle(model.order == key ? Color.sea : Color.muted)
        }.buttonStyle(.plain)
    }
}
