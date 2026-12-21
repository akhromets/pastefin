import AppKit
import SwiftUI

if CommandLine.arguments.contains("--test") { testSession(); exit(0) }
let app = NSApplication.shared
let session = Session()
session.focus(2)
let snapshot = CommandLine.arguments.contains("--snapshot")
app.setActivationPolicy(snapshot ? .accessory : .regular)
let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1110,height:744),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
window.title = "Pastefin — Mac Design Lab"
window.isReleasedWhenClosed = false
let host = NSHostingView(rootView:LabView(s:session))
window.contentView = host
window.setContentSize(NSSize(width:1110,height:744))
window.contentMinSize = NSSize(width:1010,height:690)
window.center()
let menu = NSMenu()
let main = NSMenuItem()
menu.addItem(main)
let commands = NSMenu()
commands.addItem(withTitle:"Close Window", action:#selector(NSWindow.performClose(_:)), keyEquivalent:"w")
commands.addItem(withTitle:"Quit Pastefin Lab",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
main.submenu = commands
app.mainMenu = menu
let keyMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
    if window.isKeyWindow && session.handle(event) { return nil }
    return event
}
let observer = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { _ in NSApp.terminate(nil) }
func capture(_ i: Int) {
    if i == 8 { exit(0) }
    session.reset()
    session.switchTo(Layout(rawValue:i%3)!)
    session.dark = i < 3 || i == 6
    if i == 1 { session.focus(2) }
    if i == 3 || i == 5 { session.togglePicking(); [2,1,0].forEach(session.pick) }
    if i == 6 { session.togglePicking(); [2,1,0].forEach(session.pick); session.startQueue() }
    if i == 7 { session.focus(1); session.togglePicking(); [2,1,0].forEach(session.pick) }
    if i == 4 { session.togglePicking(); [2,1,0].forEach(session.pick); session.keepOpen() }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
        host.layoutSubtreeIfNeeded()
        let rect = host.bounds
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(rect.width),pixelsHigh:Int(rect.height),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        rep.size = rect.size
        host.cacheDisplay(in:rect,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/lab/view-\(i).png"))
        capture(i+1)
    }
}
if snapshot { DispatchQueue.main.async { capture(0) } }
else { window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps:true) }
app.run()
