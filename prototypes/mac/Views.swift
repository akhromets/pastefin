import SwiftUI
import AppKit

private let sea = Color(red: 0.04, green: 0.53, blue: 0.56)
private let ink = Color(red: 0.078, green: 0.13, blue: 0.19)
private let blue = Color(red: 0.075, green: 0.41, blue: 0.92)

struct Coast: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            func p(_ x: Double, _ y: Double) -> CGPoint { .init(x:x*w,y:y*h) }
            func gradient(_ colors: [Color], _ a: Double, _ b: Double) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint:p(0,a), endPoint:p(0,b))
            }
            ctx.fill(Path(CGRect(origin:.zero,size:size)),with:gradient([Color(red:0.37,green:0.62,blue:0.82),Color(red:1,green:0.83,blue:0.66)],0,0.61))
            let r = h*0.11
            ctx.fill(Path(ellipseIn: CGRect(x:w*0.64-r,y:h*0.36-r,width:r*2,height:r*2)),with:.color(Color(red:1,green:0.95,blue:0.77)))
            func ridge(_ points:[(Double,Double)], _ color: Color) {
                var shape = Path()
                shape.move(to:p(0,1))
                for (x,y) in points { shape.addLine(to:p(x,y)) }
                shape.addLine(to:p(1,1)); shape.closeSubpath()
                ctx.fill(shape,with:.color(color))
            }
            ridge([(0,0.2),(0.19,0.41),(0.33,0.34),(0.59,0.56),(0.8,0.43),(1,0.24)],Color(red:0.45,green:0.53,blue:0.68))
            ctx.fill(Path(CGRect(x:0,y:h*0.55,width:w,height:h*0.45)),with:gradient([Color(red:0.39,green:0.77,blue:0.83),Color(red:0.02,green:0.34,blue:0.52)],0.55,1))
            for i in 0..<14 {
                let b = CGFloat(i)
                ctx.fill(Path(CGRect(x:0.64*w-r*0.5+cos(b*3)*r*0.48,y:h*(0.57+0.017*b),width:r*(1.1+sin(b)),height:h*0.006)),with:.color(.white.opacity(0.47)))
            }
            ridge([(0,0.37),(0.15,0.47),(0.23,0.59),(0.46,0.68),(0,0.74),(0,1),(1,1)],Color(red:0.075,green:0.32,blue:0.4))
            ridge([(0,0.72),(0.14,0.79),(0.32,0.96),(0.65,1),(1,0.7)],Color(red:0.03,green:0.2,blue:0.29))
        }
    }
}

struct Action: View {
    let title: String
    let icon: String
    var primary = false
    var small = false
    let run: () -> Void
    @Environment(\.isEnabled) var enabled
    @State private var over = false
    init(_ title: String, _ icon: String = "", primary: Bool = false, small: Bool = false, _ run: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.primary = primary; self.small = small; self.run = run
    }
    var body: some View {
        Button(action: run) {
            HStack(spacing: 6) {
                if !icon.isEmpty { Image(systemName:icon) }
                if !title.isEmpty { Text(title).lineLimit(1) }
            }
            .font(.system(size: small ? 12 : 13,weight:.medium))
            .padding(.horizontal,small ? 9 : 13).frame(height:small ? 27 : 32)
            .foregroundStyle(primary ? Color.white : Color.primary)
            .background(primary ? blue.opacity(over ? 0.84 : 1) : Color.primary.opacity(over ? 0.14 : 0.075),in:RoundedRectangle(cornerRadius:9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).focusable(false).onHover { over = $0 }.opacity(enabled ? 1 : 0.42)
    }
}

extension View {
    func plate(_ radius:CGFloat = 18) -> some View {
        background(.regularMaterial,in:RoundedRectangle(cornerRadius:radius,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:radius,style:.continuous).stroke(.white.opacity(0.16),lineWidth:1))
            .shadow(color:.black.opacity(0.19),radius:20,y:10)
    }
}

struct LabView: View {
    @ObservedObject var s: Session
    @FocusState var searching: Bool
    var tint: Color { s.dark ? .mint : sea }
    var body: some View {
        VStack(spacing:0) {
            toolbar
            ZStack {
                LinearGradient(colors:s.dark ? [Color(red:0.08,green:0.15,blue:0.24),Color(red:0.065,green:0.27,blue:0.32),ink] : [Color(red:0.81,green:0.88,blue:0.97),Color(red:0.82,green:0.93,blue:0.92),Color(red:0.72,green:0.82,blue:0.93)],startPoint:.topLeading,endPoint:.bottomTrailing)
                RadialGradient(colors:[.indigo.opacity(0.28),.clear],center:.bottomTrailing,startRadius:0,endRadius:760)
                VStack(spacing:18) {
                    form
                    if s.showPicker {
                        switch s.layout {
                        case .quick: quick
                        case .inspect: preview
                        case .cards: cards
                        }
                    } else if !s.floating.isEmpty {
                        floating
                    } else {
                        afterPaste
                    }
                    Spacer(minLength:0)
                }.padding(.horizontal,30).padding(.top,18)
            }
        }
        .frame(minWidth:1010, minHeight:690)
        .environment(\.colorScheme, s.dark ? .dark : .light)
        .onChange(of:s.query) { _,_ in s.filterChanged() }
        .onAppear {
            s.focusSearch = { DispatchQueue.main.async { searching = true } }
            searching = true
        }
    }

    var toolbar: some View {
        HStack(spacing:12) {
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:36,height:36)
            Text("Pastefin").font(.system(size:17,weight:.semibold))
            Text("Design Lab").foregroundStyle(.secondary)
            Spacer()
            HStack(spacing:3) {
                ForEach(Layout.allCases,id:\.rawValue) { option in
                    Button { s.switchTo(option) } label: {
                        HStack(spacing:7) {
                            Image(systemName:option.icon)
                            Text(option.label).fontWeight(.medium)
                            Text("⌘\(option.rawValue+1)").font(.system(size:11)).foregroundStyle(.secondary)
                        }.padding(.horizontal,12).frame(height:30)
                            .background(s.layout == option ? Color.primary.opacity(0.14) : .clear,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).focusable(false)
                }
            }.padding(3).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:11))
            Spacer()
            Action("Reset","arrow.counterclockwise",small:true,s.reset).help("Reset sample data  ⌘R")
            Action("",s.dark ? "sun.max" : "moon",small:true) { s.dark.toggle() }.help("Switch appearance")
        }.padding(.horizontal,20).frame(height:58).background(Color(nsColor:.windowBackgroundColor))
    }

    var form: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:7) {
                Image(systemName:"person.crop.rectangle").foregroundStyle(tint)
                Text("New contact").font(.system(size:14,weight:.semibold))
                Text("·  Select a field or press Tab").foregroundStyle(.secondary)
                Spacer()
                Image(systemName:"lock").font(.system(size:11))
                Text("Sample data only · Your clipboard stays untouched").font(.system(size:12)).foregroundStyle(.secondary)
            }
            HStack(spacing:14) {
                ForEach(0..<3, id:\.self) { i in field(i) }
            }
            HStack(spacing:8) {
                if !s.queue.isEmpty {
                    Image(systemName:"list.number").foregroundStyle(tint)
                    Text("\(s.queue.count) left").fontWeight(.semibold)
                    Action("Cancel sequence",small:true) { s.queue = [] }
                } else if s.inserted {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(tint)
                    Text("Inserted in \(s.field)").fontWeight(.medium)
                } else {
                    Image(systemName:"scope").foregroundStyle(tint)
                    Text("Destination: \(s.field)").fontWeight(.medium)
                }
                Spacer()
                if let next = s.next {
                    Text(s.queue.isEmpty ? "Repeat" : "Next").foregroundStyle(.secondary)
                    Text(samples[next].safe).lineLimit(1).truncationMode(.middle).frame(maxWidth:280,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                    Action("Paste  ⌘V",primary:true,small:true,s.again)
                } else {
                    Text("Try pasting Mira Chen, then her email and website.").foregroundStyle(.secondary)
                }
            }.font(.system(size:12)).frame(height:27)
        }.padding(.horizontal,20).padding(.vertical,14).plate(16)
    }

    func field(_ i:Int) -> some View {
        let active = s.target == i
        return VStack(alignment:.leading,spacing:5) {
            Text(Session.fields[i]).font(.system(size:12,weight:.medium)).foregroundStyle(active ? tint : .secondary)
            HStack(spacing:6) {
                Button { s.chooseField(i) } label: {
                    HStack(spacing:3) {
                        if active { Capsule().fill(tint).frame(width:2,height:17) }
                        if s.values[i].isEmpty {
                            Text(["Full name","Email address","Website URL"][i]).foregroundStyle(.secondary)
                        } else {
                            Text(s.values[i].map { samples[$0].safe }.joined(separator:"  ")).lineLimit(1).truncationMode(.head)
                        }
                        Spacer(minLength:0)
                    }.frame(height:36).contentShape(Rectangle())
                }.buttonStyle(.plain).focusable(false)
                if !s.values[i].isEmpty {
                    Button { s.values[i] = []; s.chooseField(i) } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).focusable(false).help("Clear \(Session.fields[i])")
                }
            }.padding(.horizontal,10).background(.background.opacity(0.6),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(active ? tint : Color.primary.opacity(0.13),lineWidth:active ? 1.7 : 1))
        }.frame(maxWidth:.infinity)
    }

    var searchBar: some View {
        HStack(spacing:9) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary).font(.system(size:16))
            TextField("Search copies or apps",text:$s.query).textFieldStyle(.plain).font(.system(size:16)).focused($searching)
            if !s.query.isEmpty { Button { s.query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary) }
            Action(s.onlyPins ? "All copies" : "Pinned",s.onlyPins ? "list.bullet" : "pin",small:true) { s.onlyPins.toggle(); s.filterChanged() }
            Action(s.picking ? "Cancel" : "Select multiple",s.picking ? "xmark" : "checklist",small:true,s.togglePicking)
        }.padding(.horizontal,16).frame(height:53)
    }

    var quick: some View {
        VStack(spacing:0) {
            searchBar
            Divider()
            rows(dense:true)
            Divider()
            if s.picking { selectionBar }
            else {
                HStack {
                    Text(s.active.kind == .hidden ? "Hidden items won’t repeat" : "Click to paste · ⌘V repeats the last paste").font(.system(size:12)).foregroundStyle(.secondary)
                    Spacer()
                    Action("Paste into \(s.field)  ↩",primary:true) { s.paste(s.selected) }.disabled(s.results.isEmpty)
                }.padding(.horizontal,15).frame(height:54)
            }
        }.frame(width:624).frame(maxHeight:434).plate()
    }

    func rows(dense:Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing:3) {
                    ForEach(s.results) { item in
                        row(item, dense:dense).id(item.id)
                    }
                    if s.results.isEmpty { empty }
                }.padding(8)
            }.onChange(of:s.selected) { _, id in proxy.scrollTo(id) }
        }
    }

    func row(_ item:Clip, dense: Bool) -> some View {
        let active = s.selected == item.id
        return HStack(spacing:10) {
            if s.picking { check(item.id) }
            Image(nsImage:item.appIcon).resizable().frame(width:dense ? 28 : 33,height:dense ? 28 : 33)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:4) {
                    if item.kind == .hidden { Image(systemName:"lock.fill").font(.caption) }
                    Text(item.title).font(.system(size:13.5,weight:.medium)).lineLimit(1)
                }
                if !dense { Text("\(item.source)  ·  \(item.ago)").font(.system(size:11.5)).opacity(0.72) }
            }
            Spacer(minLength:0)
            if dense { Text(item.ago).font(.system(size:11.5)).opacity(0.72) }
        }.padding(.leading,10).padding(.trailing,41).frame(height:dense ? 41 : 54)
        .foregroundStyle(active ? .white : Color.primary)
        .background(active ? blue : Color.clear,in:RoundedRectangle(cornerRadius:10))
        .contentShape(Rectangle())
        .onTapGesture {
            if s.layout == .inspect && !s.picking && NSApp.currentEvent?.clickCount == 2 {
                s.choose(item.id, immediate:true)
            } else { s.choose(item.id) }
        }
        .overlay(alignment:.trailing) { pin(item.id).foregroundStyle(active ? Color.white : Color.primary).padding(.trailing,10) }
    }

    func pin(_ id:Int) -> some View {
        Button { s.togglePin(id) } label: {
            Image(systemName:s.pins.contains(id) ? "pin.fill" : "pin").font(.system(size:12))
                .opacity(s.pins.contains(id) ? 1 : 0.55).frame(width:22,height:24).contentShape(Rectangle())
        }.buttonStyle(.plain).focusable(false).help(s.pins.contains(id) ? "Unpin" : "Pin for later")
    }

    func check(_ id:Int) -> some View {
        Group {
            if let i = s.picks.firstIndex(of:id) {
                Text("\(i+1)").font(.system(size:11,weight:.bold)).foregroundStyle(.white).frame(width:19,height:19).background(sea,in:Circle())
            } else { Image(systemName:"circle").font(.system(size:17)).opacity(0.75) }
        }
    }

    var empty: some View {
        VStack(spacing:10) {
            Image(systemName:"magnifyingglass").font(.title)
            Text("No matches").font(.headline)
            Action("Show all copies",small:true) { s.query = ""; s.onlyPins = false; s.filterChanged() }
        }.padding(32).frame(maxWidth:.infinity)
    }

    var selectionBar: some View {
        VStack(spacing:8) {
            HStack(spacing:6) {
                Text(s.picks.isEmpty ? "Choose items to reuse or paste in order." : "\(s.picks.count) selected")
                    .font(.system(size:12,weight:.semibold))
                if !s.picks.isEmpty {
                    Text(s.picks.map { samples[$0].title }.joined(separator:"  →  ")).font(.system(size:12)).lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }
            HStack(spacing:12) {
                modeButton("Keep on screen","Reuse these items in any order.","macwindow.on.rectangle",s.keepOpen).disabled(s.picks.isEmpty)
                modeButton("Paste in order","Paste the first now. ⌘V pastes the next.","list.number",s.startQueue).disabled(s.picks.count < 2)
            }
        }.padding(.horizontal,14).padding(.vertical,10)
    }

    func modeButton(_ title:String,_ detail:String,_ symbol:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:9) {
                Image(systemName:symbol).font(.title3).foregroundStyle(tint)
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.system(size:13,weight:.semibold))
                    Text(detail).font(.system(size:11.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }.padding(.horizontal,12).frame(height:53).background(.primary.opacity(0.065),in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
        }.buttonStyle(.plain).focusable(false)
    }

    var preview: some View {
        VStack(spacing:0) {
            searchBar
            Divider()
            HStack(spacing:0) {
                rows(dense:false).frame(width:346)
                Divider()
                if !s.results.isEmpty {
                    let item = s.active
                    VStack(alignment:.leading,spacing:14) {
                        HStack {
                            Image(nsImage:item.appIcon).resizable().frame(width:24,height:24)
                            Text(item.source).fontWeight(.semibold)
                            Text("·  \(item.ago)").foregroundStyle(.secondary)
                            Spacer()
                            Text(item.kind.rawValue).font(.caption.weight(.medium)).padding(.horizontal,8).padding(.vertical,4).background(.primary.opacity(0.08),in:Capsule())
                        }
                        contents(item,compact:false).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center)
                        if !s.picking {
                            HStack {
                                Action("Keep on screen","macwindow.on.rectangle") { s.picks = [item.id]; s.keepOpen() }
                                Spacer()
                                Action("Paste into \(s.field)  ↩",primary:true) { s.paste(item.id) }
                            }
                            Text("Keep this item visible to paste it in different places.").font(.system(size:12)).foregroundStyle(.secondary)
                        } else {
                            Action(s.picks.contains(item.id) ? "Remove from selection" : "Add to selection",s.picks.contains(item.id) ? "minus.circle" : "plus.circle") { s.pick(item.id) }
                        }
                    }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).background(.background.opacity(0.38))
                } else { Spacer() }
            }
            if s.picking { Divider(); selectionBar }
        }.frame(width:884).frame(maxHeight:454).plate()
    }

    @ViewBuilder func contents(_ item:Clip, compact:Bool) -> some View {
        let size: CGFloat = compact ? 15 : 21
        switch item.kind {
        case .image:
            Coast().aspectRatio(1.6,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:10))
        case .code:
            Text(item.text).font(.system(size:compact ? 12 : 15,design:.monospaced)).foregroundStyle(tint)
                .frame(maxWidth:.infinity,alignment:.leading).padding(12).background(ink.opacity(s.dark ? 0.75 : 0.06),in:RoundedRectangle(cornerRadius:10))
        case .hidden:
            VStack(spacing:7) {
                Image(systemName:"lock.fill").foregroundStyle(.secondary)
                Text(!compact && s.reveal ? item.text : item.safe).font(.system(size:size,weight:.medium,design:.monospaced))
                if !compact { Action(s.reveal ? "Hide" : "Reveal  ⌘I",small:true) { s.reveal.toggle() } }
            }
        default:
            VStack(alignment:compact ? .leading : .center,spacing:10) {
                if item.kind != .text {
                    Image(systemName:item.kind == .link ? "globe" : "envelope.fill").font(.system(size:compact ? 19 : 32)).foregroundStyle(tint)
                }
                Text(item.text).font(.system(size:size,weight:.medium)).lineLimit(compact ? 4 : 6)
                    .multilineTextAlignment(compact ? .leading : .center).minimumScaleFactor(0.8)
            }
        }
    }

    var cards: some View {
        VStack(spacing:14) {
            Group {
                HStack {
                    Image(systemName:"cursorarrow.click.2").font(.title2).foregroundStyle(tint)
                    VStack(alignment:.leading,spacing:3) {
                        Text(s.picking ? "Select the cards you need" : "Click any card to paste into \(s.field)").font(.system(size:17,weight:.semibold))
                        Text(s.picking ? "Numbers show the paste order. Click again to remove an item." : "The cards stay open. Use Tab to change fields.").foregroundStyle(.secondary)
                    }
                    Spacer()
                }.frame(maxWidth:900).padding(.horizontal,10)
                VStack(spacing:0) {
                    searchBar
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack(spacing:12) {
                                ForEach(s.results) { item in
                                    card(item).id(item.id)
                                }
                                if s.results.isEmpty { empty.frame(width:870) }
                            }.padding(14)
                        }.onChange(of:s.selected) { _,id in proxy.scrollTo(id) }
                    }
                    if s.picking { Divider(); selectionBar }
                }.frame(maxWidth:992).plate()
            }
        }.frame(maxHeight:456,alignment:.center)
    }

    func card(_ item:Clip) -> some View {
        let active = s.selected == item.id
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Image(nsImage:item.appIcon).resizable().frame(width:25,height:25)
                Text(item.source).fontWeight(.medium)
                Spacer()
                if s.picking { check(item.id) }
            }
            contents(item,compact:true).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            HStack {
                Text(item.kind.rawValue).fontWeight(.medium)
                Spacer()
                Text(item.ago)
            }.font(.system(size:11.5)).foregroundStyle(.secondary)
        }.padding(13).frame(width:216,height:194)
            .background(.background.opacity(0.72),in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(active ? tint : Color.primary.opacity(0.1),lineWidth:active ? 2 : 1))
            .contentShape(Rectangle()).onTapGesture { s.choose(item.id) }
            .overlay(alignment:.topTrailing) { if !s.picking { pin(item.id).padding(13) } }
    }

    var afterPaste: some View {
        VStack(spacing:15) {
            Image(systemName:s.queue.isEmpty ? "checkmark.circle" : "list.number").font(.system(size:29)).foregroundStyle(tint)
            Text(s.queue.isEmpty ? "History closed" : "Choose the next field, then press ⌘V").font(.title3.weight(.semibold))
            if !s.queue.isEmpty {
                ForEach(s.queue.prefix(4),id:\.self) { id in
                    HStack {
                        Text(id == s.queue.first ? "Next" : "Then").foregroundStyle(tint).frame(width:46,alignment:.leading)
                        Text(samples[id].title).lineLimit(1)
                        Spacer()
                    }
                }
                if s.queue.count > 4 { Text("+ \(s.queue.count-4) more").foregroundStyle(.secondary) }
            } else if s.last != nil {
                Text("Press ⌘V to reuse the same item in any field.").foregroundStyle(.secondary)
            }
            if s.queue.isEmpty {
                Action("Open history  ⌘F","clock.arrow.circlepath",primary:true,s.openHistory)
            } else {
                Action("Next field  ⇥","arrow.right",primary:true) { s.chooseField((s.target+1)%3) }
            }
        }.padding(24).frame(width:425).plate().padding(.top,30)
    }

    var floating: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Image(systemName:"macwindow.on.rectangle").foregroundStyle(tint)
                Text("Kept on screen").font(.headline)
                Spacer()
                Action("Back to history",small:true,s.openHistory)
            }
            Text("Click to paste into \(s.field). Items stay here until you close this panel.").foregroundStyle(.secondary).font(.system(size:12))
            ScrollView {
                VStack(spacing:6) {
                    ForEach(s.floating,id:\.self) { id in
                        let clip = samples[id]
                        Button { s.paste(id) } label: {
                            HStack {
                                Image(nsImage:clip.appIcon).resizable().frame(width:26,height:26)
                                Text(clip.title).lineLimit(1)
                                Spacer()
                                Image(systemName:"arrow.up").foregroundStyle(tint)
                            }.padding(9).background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                        }.buttonStyle(.plain).focusable(false)
                    }
                }
            }.frame(height:min(268,CGFloat(s.floating.count*51)))
        }.padding(16).frame(width:406).plate().padding(.top,24)
    }
}
