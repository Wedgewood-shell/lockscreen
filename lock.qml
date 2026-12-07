//@ pragma AppId org.wedgewood.Access.Lock
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "auth"

ShellRoot {
    Component.onCompleted: Quickshell.watchFiles = false

    Locker {
        account: Quickshell.env("WEDGEWOOD_LOCK_ACCOUNT")
        autoStart: Quickshell.env("WEDGEWOOD_LOCK_AUTOSTART") === "1"
        liveWallpaper: Quickshell.env("WEDGEWOOD_LIVE_WALLPAPER") === "1"
        wallpaperCommand: Quickshell.env("WEDGEWOOD_WALLPAPERCTL") ?? ""
        lockReason: Quickshell.env("NIRI_LOCK_REASON") ?? ""
        unlockCommand: Quickshell.env("WEDGEWOOD_UNLOCK_COMMAND") ?? ""
        bootLockAck: Quickshell.env("WEDGEWOOD_BOOT_ACK") ?? ""
    }
}
