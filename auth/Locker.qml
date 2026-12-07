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
                sessionLock.locked = false;
                Qt.callLater(Qt.quit);
            } else {
                root.feedbackIsError = true;
                root.feedback = result === PamResult.Error ? qsTr("PAM is unavailable. Verify the locker’s PAM configuration.")
                                                           : qsTr("Authentication failed. Try again.");
            }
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

    WlSessionLock {
        id: sessionLock
        locked: root.account.length > 0

        WlSessionLockSurface {
            color: Theme.base

            AccessView {
                anchors.fill: parent
                timestamp: clock.date
                accountName: root.account
                lockMode: true
                promptText: root.prompt
                actionText: pam.active && !root.waitingForResponse ? qsTr("Authenticating…") : qsTr("Unlock")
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
