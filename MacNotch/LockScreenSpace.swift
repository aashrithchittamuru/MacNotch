// LockScreenSpace.swift
// Normal windows can't appear over the macOS lock screen. Windows moved into a
// private SkyLight space with a very high absolute level can, which is how the
// island stays visible (and animates) while the Mac is locked.
// Private API, looked up at runtime: if anything is missing it simply does nothing.

import AppKit
import os

final class LockScreenSpace {
    static let shared = LockScreenSpace()

    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias SpaceCreateFn = @convention(c) (Int32, Int32, Int32) -> Int
    private typealias SpaceSetLevelFn = @convention(c) (Int32, Int, Int32) -> Int32
    private typealias ShowSpacesFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindowsFn = @convention(c) (Int32, Int, CFArray, Int32) -> Int32

    private let log = Logger(subsystem: "com.gng.MacNotch", category: "island")
    private let connection: Int32
    private let space: Int
    private let addWindows: AddWindowsFn?
    private weak var adopted: NSWindow?

    private init() {
        let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        func fn<T>(_ name: String, _: T.Type) -> T? {
            lib.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: T.self) }
        }
        guard let mainConnection = fn("SLSMainConnectionID", MainConnectionFn.self),
              let create = fn("SLSSpaceCreate", SpaceCreateFn.self),
              let setLevel = fn("SLSSpaceSetAbsoluteLevel", SpaceSetLevelFn.self),
              let show = fn("SLSShowSpaces", ShowSpacesFn.self),
              let add = fn("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindowsFn.self) else {
            connection = 0; space = 0; addWindows = nil
            log.error("SkyLight lock-screen space unavailable")
            return
        }
        connection = mainConnection()
        space = create(connection, 1, 0)
        _ = setLevel(connection, space, 400)
        _ = show(connection, [space] as CFArray)
        addWindows = add
        log.notice("Lock-screen space ready (\(self.space))")
    }

    /// Moves the window into the lock-screen space for good: it is then shown above
    /// the desktop, full-screen apps and the lock screen alike, and doesn't take
    /// part in the lock / unlock / Spaces animations.
    func adopt(_ window: NSWindow) {
        window.canBecomeVisibleWithoutLogin = true
        guard let addWindows, space != 0 else { return }
        adopted = window
        _ = addWindows(connection, space, [window.windowNumber] as CFArray, 7)
        log.notice("Island window moved to lock-screen space")
    }
}
