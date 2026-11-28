// Spike S9: can a window of another app be moved to another Space without SIP changes?
// Usage: s9 <windowID> <targetSpaceID> [direct|compat]
import CoreGraphics
import Foundation

let H = UnsafeMutableRawPointer(bitPattern: -2)
_ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
func sym<T>(_ n: String, _ t: T.Type) -> T? { dlsym(H, n).map { unsafeBitCast($0, to: t) } }

let mainConn = sym("CGSMainConnectionID", (@convention(c) () -> Int32).self)!
let spacesFor = sym("CGSCopySpacesForWindows", (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)!
let moveDirect = sym("SLSMoveWindowsToManagedSpace", (@convention(c) (Int32, CFArray, UInt64) -> Void).self)
let setCompat = sym("SLSSpaceSetCompatID", (@convention(c) (Int32, UInt64, Int32) -> Int32).self)
let setWorkspace = sym("SLSSetWindowListWorkspace", (@convention(c) (Int32, UnsafeMutablePointer<UInt32>, Int32, Int32) -> Int32).self)
print("symbols: direct=\(moveDirect != nil) compat=\(setCompat != nil) workspace=\(setWorkspace != nil)")

let args = CommandLine.arguments
guard args.count >= 3, var wid = UInt32(args[1]), let target = UInt64(args[2]) else { exit(0) }
let cid = mainConn()
func where_() -> [UInt64] {
    (spacesFor(cid, 7, [NSNumber(value: wid)] as CFArray)?.takeRetainedValue() as? [NSNumber])?.map(\.uint64Value) ?? []
}
print("before: \(where_())")
if args.count > 3, args[3] == "compat", let setCompat, let setWorkspace {
    let a = setCompat(cid, target, 0x79616265)
    let b = setWorkspace(cid, &wid, 1, 0x79616265)
    let c = setCompat(cid, target, 0)
    print("compat results: \(a) \(b) \(c)")
} else if let moveDirect {
    moveDirect(cid, [NSNumber(value: wid)] as CFArray, target)
}
usleep(300_000)
print("after: \(where_())")
