import SwiftUI
import AppKit

struct LocationMenu:View {
    @ObservedObject var model:DirectoryModel
    @EnvironmentObject var app:AppState
    private var key:String {
        guard model.remote,let s = model.session else{return "mac"}
        return s.profile.id.uuidString+"@"+s.profile.address
    }
    private var saved:[String] { app.data.locations?[key] ?? [] }
    private var bookmarked:Bool {saved.contains(model.path)}
    var body:some View {
        Menu {
            Button("主目录"){model.go(model.home)}
            Button("根目录 /"){model.go("/")}
            if !model.remote {
                Button("桌面"){model.go("~/Desktop")}
                Button("文稿"){model.go("~/Documents")}
                Button("下载"){model.go("~/Downloads")}
                Button("磁盘与外置卷"){model.go("/Volumes")}
            }
            if !model.remote || model.session?.keep == true {
                Divider()
                Button(bookmarked ? "取消收藏当前目录":"收藏当前目录") {
                    var store = app.data.locations ?? [:]
                    var paths = saved
                    if bookmarked {paths.removeAll{$0 == model.path}} else {paths.append(model.path)}
                    store[key] = paths.isEmpty ? nil:paths
                    app.data.locations = store
                    app.persist()
                }.disabled(model.busy || !model.message.isEmpty)
                if !saved.isEmpty {
                    Section("常用目录"){
                        ForEach(saved,id:\.self){folder in
                            Button(folder == model.path ? "✓  "+folder:folder) {model.go(folder)}
                        }
                    }
                    Menu("管理收藏") {
                        ForEach(saved,id:\.self){folder in
                            Button("移除 "+folder){
                                var store = app.data.locations ?? [:]
                                store[key]?.removeAll{$0 == folder}
                                app.data.locations = store
                                app.persist()
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName:bookmarked ? "star.fill":"star").font(.system(size:12.5,weight:.medium))
                .foregroundStyle(bookmarked ? Color.orange:Color.muted).frame(width:21,height:25)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("快速前往与收藏文件夹").accessibilityLabel("快速前往与收藏文件夹")
    }
}

struct CommandMenu:View {
    @ObservedObject var session:Session
    @LocalState private var open = false
    private let commands = [
        ("当前目录","pwd"),
        ("显示隐藏文件与权限","ls -lah"),
        ("当前账户","whoami"),
        ("磁盘占用","df -h"),
        ("系统运行时间","uptime"),
        ("系统信息","uname -a")
    ]
    var body:some View {
        SmallAction("text.badge.plus","常用命令",size:15,color:Color(hex:0xbecedb),side:26){open.toggle()}
            .disabled(session.terminal == nil || session.terminal?.ended == true)
            .popover(isPresented:$open,arrowEdge:.bottom){
                VStack(alignment:.leading,spacing:8){
                    Text("常用命令").font(.system(size:15,weight:.semibold)).foregroundStyle(Color.ink)
                    Text("选择后填入终端，按回车执行。").font(.system(size:12)).foregroundStyle(Color.muted)
                    Line()
                    if session.hasFiles {
                        Button {
                            open = false
                            DispatchQueue.main.async {session.remote.changeDirectoryInTerminal()}
                        } label: {
                            Label("进入远程文件栏的目录",systemImage:"folder").foregroundStyle(Color.sea)
                        }.buttonStyle(.plain).padding(.vertical,5)
                        Line()
                    }
                    ForEach(commands.indices,id:\.self){index in
                        let item = commands[index]
                        Button {
                            open = false
                            session.terminal?.paste(item.1)
                            session.focusIfNeeded()
                        } label: {
                            HStack{
                                Text(item.0).foregroundStyle(Color.ink)
                                Spacer()
                                Text(item.1).font(.system(size:12.5,weight:.medium,design:.monospaced)).foregroundStyle(Color.sea)
                                    .padding(.horizontal,7).padding(.vertical,3)
                                    .background(Color.seaSoft,in:RoundedRectangle(cornerRadius:5))
                            }.frame(height:27).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(16).frame(width:270)
            }
    }
}
