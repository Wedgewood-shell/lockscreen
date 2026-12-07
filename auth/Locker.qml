pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import "../ui"

Scope {
    id: root

    required property string account
    property string pamDirectory: "/etc/pam.d"
    property string pamService: "wedgewood-access"
    property bool waitingForResponse: false
    property bool authenticated: false
    property string prompt: ""
    property bool secretPrompt: true
    property string feedback: ""
    property bool feedbackIsError: false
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

    function wallpaper(mode: string): void {
        if (wallpaperCommand !== "")
            Quickshell.execDetached([wallpaperCommand, mode]);
    }

    function submit(response: string): void {
        if (!sessionLock.secure || authenticated)
            return;
        if (!pam.active) {
            feedbackIsError = false;
            feedback = qsTr("Starting authentication…");
            if (pam.start())
                authDeadline.restart();
        } else if (waitingForResponse && pam.responseRequired) {
            waitingForResponse = false;
            feedbackIsError = false;
            feedback = qsTr("Checking credentials…");
            authDeadline.restart();
            pam.respond(response);
        }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    Timer {
        id: authDeadline
        interval: 60000
        onTriggered: {
            root.waitingForResponse = false;
            pam.abort();
            root.feedback = qsTr("Authentication timed out. Try again.");
            root.feedbackIsError = true;
        }
    }

    PamContext {
        id: pam
        config: root.pamService
        configDirectory: root.pamDirectory
        user: root.account

        onPamMessage: {
            if (responseRequired) {
                root.prompt = message.trim() || qsTr("Authentication response");
                root.secretPrompt = !responseVisible;
                root.waitingForResponse = true;
            }
            root.feedback = responseRequired ? root.prompt : message;
            root.feedbackIsError = messageIsError;
            authDeadline.restart();
        }

        onCompleted: result => {
            authDeadline.stop();
            root.waitingForResponse = false;
            if (result === PamResult.Success && sessionLock.secure) {
                root.authenticated = true;
                if (root.bootLockAck !== "")
                    Quickshell.execDetached(["/bin/sh", "-c", (root.unlockCommand || ":") + "\nrm -f -- \"$1\"",
                                             "sh", root.bootLockAck]);
                else if (root.unlockCommand !== "")
                    Quickshell.execDetached(["/bin/sh", "-c", root.unlockCommand]);
                // Fade the lock screen out while still locked, then release the lock; the
                // compositor then zooms the desktop back in.
                releaseLock.start();
            } else {
                root.feedbackIsError = true;
                root.feedback = result === PamResult.Error ? qsTr("PAM is unavailable. Verify the locker’s PAM configuration.")
                                                           : qsTr("Authentication failed. Select Try again.");
            }
        }
    }

    Timer {
        id: releaseLock
        interval: 200
        onTriggered: {
            // Together with the compositor's unlock transition, as the desktop zooms back in.
            root.wallpaper("unlock");
            sessionLock.locked = false;
            Qt.callLater(Qt.quit);
        }
    }

    IpcHandler {
        target: "lock"

        // Report the compositor's acknowledgement, not just our request.
        function secure(): bool { return sessionLock.secure; }
    }

    Timer {
        // No fallback window: if the lock could not be acquired, leave visibly unlocked.
        running: !sessionLock.secure
        interval: 8000
        onTriggered: {
            console.error("Wedgewood Access: Niri did not acknowledge the session lock");
            Qt.exit(1);
        }
    }

    // Switch the wallpaper as the lock starts, together with the compositor's lock transition,
    // not after it is confirmed (which waits for the transition to finish).
    // With the lid closed before sleep, nobody sees it: switch at once.
    Component.onCompleted: {
        if (account.length > 0)
            wallpaper(lockReason === "lid-sleep" ? "lock-now" : "lock");
    }

    WlSessionLock {
        id: sessionLock
        locked: root.account.length > 0

        onSecureChanged: {
            if (secure && root.autoStart)
                root.submit("");
        }

        WlSessionLockSurface {
            color: root.liveWallpaper ? "transparent" : Theme.base

            AccessView {
                anchors.fill: parent
                opacity: root.authenticated ? 0 : 1
                Behavior on opacity {
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
                drawBackground: !root.liveWallpaper
                timestamp: clock.date
                accountName: root.account
                lockMode: true
                promptText: root.prompt
                actionText: pam.active && !root.waitingForResponse ? qsTr("Authenticating…")
                            : root.feedbackIsError ? qsTr("Try again") : qsTr("Unlock")
                actionOnly: !root.waitingForResponse
                acceptingInput: sessionLock.secure && !root.authenticated && (!pam.active || root.waitingForResponse)
                secretPrompt: root.secretPrompt
                feedback: sessionLock.secure ? root.feedback : qsTr("Securing your session…")
                feedbackIsError: root.feedbackIsError
                onSubmitted: response => root.submit(response)
            }
        }
    }
}
