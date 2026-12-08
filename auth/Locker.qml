pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../ui"

// The standalone locker: LockSession with the shared AccessView on every output.
Scope {
    id: root

    required property string account
    property string pamDirectory: "/etc/pam.d"
    property string pamService: "wedgewood-access"
    // Boot lock: start PAM right away so face authentication can run without a key press.
    property bool autoStart: false
    // A wallpaper keeps rendering beneath the lock surface (Niri show-under-lock-screen).
    property bool liveWallpaper: false
    // Optional controller accepting "lock" and "unlock" (e.g. wallpaperctl).
    property string wallpaperCommand: ""
    // Why the compositor started the lock (Niri's `NIRI_LOCK_REASON`), e.g. "lid-sleep".
    property string lockReason: ""
    // Optional shell command run after a successful unlock.
    property string unlockCommand: ""
    // Boot lock acknowledgement to remove once unlocked (after unlockCommand finishes),
    // releasing session helpers that wait for the boot lock.
    property string bootLockAck: ""

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    LockSession {
        id: session
        account: root.account
        pamDirectory: root.pamDirectory
        pamService: root.pamService
        locked: root.account.length > 0
        autoStart: root.autoStart
        wallpaperCommand: root.wallpaperCommand
        lockReason: root.lockReason
        unlockCommand: root.unlockCommand
        bootLockAck: root.bootLockAck
        // Fade the lock screen out while still locked, then release the lock; the
        // compositor then zooms the desktop back in.
        autoReleaseDelay: 200
        onReleased: Qt.callLater(Qt.quit)
        onLockFailed: Qt.exit(1)

        surface: WlSessionLockSurface {
            // Everything, including any background, is drawn by the view, which fades
            // itself in and out (the compositor may show this surface at full opacity at once).
            color: "transparent"

            AccessView {
                id: view
                anchors.fill: parent
                // With the lid closed before sleep, nobody sees it: no fade.
                opacity: session.authenticated || !shown ? 0 : 1
                property bool shown: root.lockReason === "lid-sleep"
                Component.onCompleted: shown = true
                Behavior on opacity {
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
                drawBackground: !root.liveWallpaper
                timestamp: clock.date
                accountName: root.account
                lockMode: true
                promptText: session.prompt
                actionText: session.pamActive && !session.waitingForResponse ? qsTr("Authenticating…")
                            : session.feedbackIsError ? qsTr("Try again") : qsTr("Unlock")
                actionOnly: !session.waitingForResponse
                acceptingInput: session.secure && !session.authenticated && (!session.pamActive || session.waitingForResponse)
                secretPrompt: session.secretPrompt
                feedback: session.secure ? session.feedback : qsTr("Securing your session…")
                feedbackIsError: session.feedbackIsError
                onSubmitted: response => session.submit(response)
            }
        }
    }

    IpcHandler {
        target: "lock"

        // Report the compositor's acknowledgement, not just our request.
        function secure(): bool { return session.secure; }
    }
}
