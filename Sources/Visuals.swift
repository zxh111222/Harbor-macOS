import SwiftUI
import AppKit
typealias LocalState<Value> = SwiftUI.State<Value>

extension Color {
    init(hex:UInt32) { self.init(.sRGB,red:Double(hex>>16)/255,green:Double(hex>>8&255)/255,blue:Double(hex&255)/255,opacity:1) }
    static func adaptive(_ light:UInt32,_ dark:UInt32) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            let h = appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark:light
            return NSColor(srgbRed:CGFloat(h>>16)/255,green:CGFloat(h>>8&255)/255,blue:CGFloat(h&255)/255,alpha:1)
        })
    }
    static let sea = adaptive(0x00796f,0x53d2bf)
    static let seaSoft = adaptive(0xe7f6f2,0x143936)
    static let ink = adaptive(0x172f42,0xeaf2fa)
    static let muted = adaptive(0x5f7181,0xa2b4c4)
    static let faint = adaptive(0x748392,0x97a9b9)
    static let line = adaptive(0xdfe6eb,0x35414a)
    static let fieldLine = adaptive(0xcdd8e0,0x42515c)
    static let mainBG = adaptive(0xfefefe,0x192128)
    static let panelBG = adaptive(0xf5f8fa,0x202b34)
    static let sidebarBG = adaptive(0xeff4f7,0x151e26)
    static let fieldBG = adaptive(0xffffff,0x222e37)
    static let selectedBG = adaptive(0xd8eae9,0x233f43)
    static let warn = adaptive(0x996011,0xface7e)
    static let danger = adaptive(0xb32f3c,0xff8585)
    static let terminalBG = Color(hex:0x101d2c)
}

struct Mark: View {
    let size:CGFloat
    var body:some View {
        Image(nsImage:NSImage(named:"Mark") ?? NSApplication.shared.applicationIconImage)
            .resizable().interpolation(.high).frame(width:size,height:size)
            .accessibilityHidden(true)
    }
}
struct SmallAction: View {
    let symbol:String
    let hint:String
    var size:CGFloat = 14
    var color:Color = .muted
    var side:CGFloat = 28
    var action:()->Void
    @LocalState private var hover = false
    @Environment(\.isEnabled) private var enabled
    init(_ symbol:String,_ hint:String,size:CGFloat = 14,color:Color = .muted,side:CGFloat = 28,action:@escaping ()->Void) {
        self.symbol = symbol;self.hint = hint;self.size = size;self.color = color;self.side = side;self.action = action
    }
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size,weight:.medium)).foregroundStyle(color)
                .frame(width:side,height:side)
                .background(hover && enabled ? color.opacity(0.11):.clear,in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(hint).help(hint)
        .opacity(enabled ? 1:0.4).onHover {hover = $0}
    }
}

struct HarborButton: ButtonStyle {
    enum Tone {case primary,regular,quiet,warning}
    var tone:Tone = .primary
    var compact = false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        let primary = tone == .primary
        let fill:Color = primary ? Color(hex:0x087e73) : tone == .warning ? .danger : tone == .quiet ? .clear:.fieldBG
        return configuration.label
            .font(.system(size:compact ? 12.5 : 14,weight:.semibold))
            .foregroundStyle(primary || tone == .warning ? .white : tone == .quiet ? Color.muted : Color.ink)
            .padding(.horizontal,compact ? 11:17).frame(height:compact ? 30:38)
            .background(RoundedRectangle(cornerRadius:compact ? 7:9,style:.continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius:compact ? 7:9,style:.continuous).strokeBorder(tone == .regular ? Color.fieldLine : .clear,lineWidth:1))
            .brightness(configuration.isPressed ? -0.08:0)
            .opacity(enabled ? 1:0.45)
            .contentShape(Rectangle())
    }
}

struct StatusDot:View {
    var color:Color
    var body:some View {
        Circle().fill(color).frame(width:7,height:7).padding(3)
            .background(Circle().fill(color.opacity(0.13))).accessibilityHidden(true)
    }
}
struct SectionLabel:View {
    var title:String
    var hint:String = ""
    init(_ title:String,_ hint:String = ""){self.title = title;self.hint = hint}
    var body:some View {
        HStack(spacing:7) {
            Text(title).font(.system(size:13,weight:.medium)).foregroundStyle(Color.ink)
            if !hint.isEmpty {Text(hint).font(.system(size:12)).foregroundStyle(Color.faint)}
        }
    }
}
struct Line:View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Color.line).frame(width:vertical ? 1:nil,height:vertical ? nil:1)
    }
}
struct InfoLine:View {
    let text:String
    var symbol = "info.circle"
    var color:Color = .muted
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:7) {
            Image(systemName:symbol)
            Text(text).lineSpacing(3).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }.font(.system(size:12.5)).foregroundStyle(color).frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct HarborInput:View {
    var title:String
    var prompt:String
    @Binding var value:String
    var symbol:String = ""
    var hint = ""
    var secure = false
    var submit:(()->Void)?
    @FocusState private var focused:Bool
    @LocalState private var revealed = false
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            if !title.isEmpty {SectionLabel(title,hint)}
            HStack(spacing:9) {
                if !symbol.isEmpty {Image(systemName:symbol).font(.system(size:14)).foregroundStyle(focused ? Color.sea:Color.faint).frame(width:17)}
                Group {
                    if secure && !revealed {SecureField(prompt,text:$value)}
                    else {TextField(prompt,text:$value)}
                }
                .focused($focused).font(.system(size:14)).foregroundStyle(Color.ink)
                .accessibilityLabel(title.isEmpty ? prompt:title)
                .textFieldStyle(.plain).onSubmit {submit?()}
                if secure {
                    SmallAction(revealed ? "eye.slash":"eye",revealed ? "隐藏":"显示",size:13,side:22){revealed.toggle()}
                }
            }
            .padding(.horizontal,11).frame(height:38)
            .background(Color.fieldBG,in:RoundedRectangle(cornerRadius:8,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(focused ? Color.sea : Color.fieldLine,lineWidth:focused ? 1.6:1))
            .contentShape(Rectangle()).onTapGesture {focused = true}
        }
    }
}
struct DragHandle:NSViewRepresentable {
    class Handle:NSView {
        override var mouseDownCanMoveWindow:Bool {true}
        override func mouseDown(with event:NSEvent) {
            if event.clickCount == 2 {window?.performZoom(nil)}
            else {window?.performDrag(with:event)}
        }
    }
    func makeNSView(context:Context)->Handle {Handle()}
    func updateNSView(_ nsView:Handle,context:Context){}
}
