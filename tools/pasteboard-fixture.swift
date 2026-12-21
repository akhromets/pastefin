import AppKit

guard CommandLine.arguments.count == 3, let id = UUID(uuidString: CommandLine.arguments[2]) else { exit(2) }
let pb = NSPasteboard(name: .init("pastefin.fixture." + id.uuidString))
if CommandLine.arguments[1] == "write" {
    pb.clearContents()
    guard pb.setString("Pastefin sample", forType: .string) else { exit(1) }
} else {
    let ok = pb.string(forType: .string) == "Pastefin sample" &&
        pb.types?.contains(.init("dev.local.clipstack.own")) == true
    pb.releaseGlobally()
    print("Cross-process clipboard round trip:", ok)
    exit(ok ? 0 : 1)
}
