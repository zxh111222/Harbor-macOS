import SwiftUI
import AppKit

struct TransfersView:View {
    @EnvironmentObject var app:AppState
    @LocalState var filter = 0
    var items:[Transfer] {app.transfers.filter {filter == 0 || (filter == 1 && $0.status.active) || (filter == 2 && $0.status == .done) || (filter == 3 && $0.status == .failed)}}
    var body:some View {
        VStack(spacing:0){
            Header(title:"传输队列"){
                Button("清除已结束"){app.clearFinished()}
                    .buttonStyle(HarborButton(tone:.regular,compact:true))
                    .disabled(!app.transfers.contains(where:{!$0.status.active}))
            }
            HStack{
                Picker("",selection:$filter) {
                    Text("全部").tag(0)
                    Text("进行中").tag(1)
                    Text("已完成").tag(2)
                    Text("失败").tag(3)
                }.pickerStyle(.segmented).frame(width:310).labelsHidden()
                Spacer()
                Text("本次启动共 \(app.transfers.count) 项").foregroundStyle(Color.muted).font(.system(size:12))
            }.padding(.horizontal,22).padding(.vertical,16)
            Line()
            if items.isEmpty {
                Spacer()
                Image(systemName:"arrow.up.arrow.down.circle")
                    .font(.system(size:42,weight:.light)).foregroundStyle(Color.sea)
                    .padding(20).background(Color.seaSoft,in:Circle())
                Text(filter == 0 ? "暂无传输任务":"没有符合条件的任务").font(.system(size:19,weight:.semibold)).foregroundStyle(Color.ink).padding(.top,16)
                Text("在文件视图选择上传或下载，也可以在双栏之间拖放。")
                    .font(.system(size:13)).foregroundStyle(Color.muted).padding(.top,9)
                if app.sessions.isEmpty {Button("新建连接"){app.newConnection()}.buttonStyle(HarborButton()).padding(.top,19)}
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(items){task in
                            TransferRow(task:task,compact:false)
                            Line()
                        }
                    }
                }
            }
        }.background(Color.mainBG)
    }
}
struct QueueDrawer:View {
    @ObservedObject var session:Session
    @EnvironmentObject var app:AppState
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Text("传输队列").font(.system(size:12.5,weight:.semibold)).foregroundStyle(Color.ink)
                Text("\(session.runningCount) 项进行中").font(.system(size:11.5)).foregroundStyle(Color.muted)
                Spacer()
                Button("查看全部"){app.show(.transfers)}.buttonStyle(.plain).foregroundStyle(Color.sea).font(.system(size:12))
                SmallAction("chevron.down","收起队列",size:12,side:22){session.showQueue = false}
            }.padding(.horizontal,14).frame(height:30).background(Color.panelBG)
            if session.queue.isEmpty {
                Text("还没有传输任务").foregroundStyle(Color.muted).font(.system(size:12)).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0){
                        ForEach(session.queue.sorted(by:{($0.status.active && $0.status != .queued) && (!$1.status.active || $1.status == .queued)})){task in
                            TransferRow(task:task,compact:true)
                            Line()
                        }
                    }
                }
            }
        }.background(Color.mainBG)
    }
}
struct TransferRow:View {
    @ObservedObject var task:Transfer
    @EnvironmentObject var app:AppState
    var compact:Bool
    var stateColor:Color {
        switch task.status {case .failed:return .danger;case .conflict:return .warn;case .done,.running:return .sea;default:return .muted}
    }
    var session:Session? {app.session(task.sessionID)}
    var body:some View {
        HStack(spacing:12) {
            Image(systemName:task.upload ? "arrow.up":"arrow.down")
                .font(.system(size:14,weight:.semibold))
                .foregroundStyle(task.upload ? Color.sea:Color.adaptive(0x2779c0,0x79baff))
                .frame(width:compact ? 26:35,height:compact ? 26:35)
                .background(task.upload ? Color.seaSoft:Color.blue.opacity(0.11),in:RoundedRectangle(cornerRadius:8))
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:8){
                    Text(task.name).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.ink)
                    if !compact {Text(task.server).font(.system(size:11.5)).lineLimit(1).foregroundStyle(Color.muted)}
                }
                if task.status == .failed {
                    Text(task.detail).lineLimit(compact ? 1:3).font(.system(size:11.5)).foregroundStyle(Color.danger).textSelection(.enabled)
                } else if task.status == .running {
                    ProgressView(value:task.fraction).progressViewStyle(.linear).tint(Color.sea).controlSize(.small)
                } else {
                    Text(task.upload ? "上传到 \(task.destination)" : "下载到 \(task.destination.shortPath)")
                        .lineLimit(1).truncationMode(.middle).font(.system(size:11.5)).foregroundStyle(Color.muted)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            VStack(alignment:.trailing,spacing:4) {
                if task.status == .running {
                    Text("\(bytes(task.done)) / \(bytes(task.total))")
                    if task.speed>0 {Text("\(bytes(Int64(task.speed)))/s").foregroundStyle(Color.sea)}
                } else if task.status == .done {Text(bytes(task.total))}
            }.font(.system(size:11.5)).monospacedDigit().foregroundStyle(Color.muted)
            Text(task.status.rawValue).font(.system(size:12,weight:.medium)).foregroundStyle(stateColor).frame(width:60)
            HStack(spacing:3){
                if task.status == .conflict {
                    Button("处理"){app.show(.session(task.sessionID))}.buttonStyle(HarborButton(compact:true))
                } else if task.status.active {
                    SmallAction("xmark.circle","取消传输",size:16){session?.cancel(task)}.disabled(task.status == .cancelling)
                } else if task.status == .done {
                    SmallAction("magnifyingglass","在访达中显示",size:14){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:task.localFile)])}
                } else {
                    SmallAction("arrow.clockwise","重新传输",size:14){app.retry(task)}.disabled(session?.connected != true)
                }
            }.frame(width:65,alignment:.trailing)
        }.padding(.horizontal,compact ? 14:22).padding(.vertical,compact ? 8:16)
            .help(task.status == .failed ? task.detail : "\(task.source) → \(task.destination)")
    }
}
struct ConflictView:View {
    @ObservedObject var session:Session
    @ObservedObject var task:Transfer
    var body:some View {
        ZStack{
            Color.black.opacity(0.26).contentShape(Rectangle()).onTapGesture{}
            VStack(alignment:.leading,spacing:16) {
                Label("已存在同名项目",systemImage:"doc.on.doc").font(.system(size:18,weight:.semibold)).foregroundStyle(Color.ink)
                Text(task.destination).font(.system(size:13,design:.monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true).foregroundStyle(Color.muted)
                if task.canReplace {
                    Text("原文件 \(bytes(task.oldSize))，新文件 \(bytes(task.total))。替换后无法撤销。").foregroundStyle(Color.muted)
                } else {
                    Text("目标是文件夹或链接，无法直接替换。").foregroundStyle(Color.muted)
                }
                HStack {
                    Button("跳过"){session.resolveConflict("skip")}.buttonStyle(HarborButton(tone:.regular))
                    Spacer()
                    if task.canReplace {Button("替换"){session.resolveConflict("replace")}.buttonStyle(HarborButton(tone:.warning))}
                    Button("保留两份"){session.resolveConflict("copy")}.buttonStyle(HarborButton())
                }
            }.padding(24).frame(width:445).background(Color.fieldBG,in:RoundedRectangle(cornerRadius:16)).shadow(color:.black.opacity(0.15),radius:22,y:5)
        }
    }
}
