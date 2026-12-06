import AppKit
@_silgen_name("CGSMainConnectionID") func CGSMainConnectionID() -> Int32
@_silgen_name("CGSGetWindowTags") func CGSGetWindowTags(_ c: Int32, _ w: UInt32, _ t: UnsafeMutablePointer<UInt32>, _ n: Int32) -> Int32
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
func tags(_ b: NSWindow.CollectionBehavior, _ name: String) {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
    w.collectionBehavior = b
    w.orderFront(nil)
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    var t: [UInt32] = [0, 0]
    _ = CGSGetWindowTags(CGSMainConnectionID(), UInt32(w.windowNumber), &t, 64)
    print(name, String(UInt64(t[1]) << 32 | UInt64(t[0]), radix: 16))
    w.close()
}
tags([], "default        ")
tags([.moveToActiveSpace], "moveToActive   ")
tags([.canJoinAllSpaces], "canJoinAll     ")
tags([.managed], "managed        ")
