pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pam
import Quickshell.Wayland

// The session lock and its PAM conversation, without any UI. A client supplies the lock
// surface (`surface`, a WlSessionLockSurface component) and drives it from this state:
// the standalone locker (Locker.qml) and the Wedgewood shell, which morphs its island into
// the dialog, both use it.
Scope {
    id: root

    required property string account
    property string pamDirectory: "/etc/pam.d"
    property string pamService: "wedgewood-access"
    // Hold the session lock. Set it to lock; `release()` clears it.
    property bool locked: false
    // The lock surface for each output.
    property Component surface
    // Start PAM as soon as the lock is secure, so face authentication runs without a key
    // press (the boot lock).
    property bool autoStart: false
    // Optional controller accepting "lock", "lock-now" and "unlock" (e.g. wallpaperctl).
    property string wallpaperCommand: ""
    // Why the lock started (Niri's `NIRI_LOCK_REASON`), e.g. "lid-sleep".
    property string lockReason: ""
    // Optional shell command run after a successful unlock.
    property string unlockCommand: ""
    // Boot lock acknowledgement to remove once unlocked (after unlockCommand finishes),
    // releasing session helpers that wait for the boot lock.
    property string bootLockAck: ""
    // Release the lock by itself, `autoReleaseDelay` ms after authenticating. Off for a
    // client that animates first and then calls `release()`.
    property bool autoRelease: true
    property int autoReleaseDelay: 200

    readonly property bool secure: sessionLock.secure
    readonly property bool pamActive: pam.active
    property bool waitingForResponse: false
    property bool authenticated: false
    property string prompt: ""
    property bool secretPrompt: true
    property string feedback: ""
    property bool feedbackIsError: false

    // The compositor did not acknowledge the lock in time (it is not held).
    signal lockFailed()
    // The lock was released (after a successful authentication).
    signal released()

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

    // Release the lock; only after a successful authentication.
    function release(): void {
        if (!authenticated || !locked)
            return;
        // Together with the compositor's unlock transition, as the desktop zooms back in.
        wallpaper("unlock");
        locked = false;
        released();
    }

    function reset(): void {
        authDeadline.stop();
        if (pam.active)
            pam.abort();
        waitingForResponse = false;
        authenticated = false;
        prompt = "";
        secretPrompt = true;
        feedback = "";
        feedbackIsError = false;
    }

    // Switch the wallpaper as the lock starts, together with the compositor's lock transition,
    // not after it is confirmed (which waits for the transition to finish).
    // With the lid closed before sleep, nobody sees it: switch at once.
    onLockedChanged: {
        if (locked) {
            reset();
            wallpaper(lockReason === "lid-sleep" ? "lock-now" : "lock");
        }
    }
    Component.onCompleted: {
        if (locked)
            wallpaper(lockReason === "lid-sleep" ? "lock-now" : "lock");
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
                if (root.autoRelease)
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
        interval: root.autoReleaseDelay
        onTriggered: root.release()
    }

    Timer {
        // No fallback window: if the lock could not be acquired, report it, visibly unlocked.
        running: root.locked && !sessionLock.secure
        interval: 8000
        onTriggered: {
            console.error("Wedgewood Access: Niri did not acknowledge the session lock");
            root.locked = false;
            root.lockFailed();
        }
    }

    WlSessionLock {
        id: sessionLock
        locked: root.locked && root.account.length > 0
        surface: root.surface

        onSecureChanged: {
            if (secure && root.autoStart)
                root.submit("");
        }
    }
}
