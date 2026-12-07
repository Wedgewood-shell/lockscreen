//@ pragma AppId org.wedgewood.Access.Lock
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "auth"

ShellRoot {
    Component.onCompleted: Quickshell.watchFiles = false

    Locker {
        account: Quickshell.env("WEDGEWOOD_LOCK_ACCOUNT")
    }
}
