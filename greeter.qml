//@ pragma AppId org.wedgewood.Access.Greeter
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Greetd
import "ui"

ShellRoot {
    id: root

    property string account: ""
    property string prompt: ""
    property bool waitingForResponse: false
    property bool secretPrompt: true
    property string feedback: ""
    property bool feedbackIsError: false
    readonly property bool starting: Greetd.state === GreetdState.Launching
                                     || Greetd.state === GreetdState.Launched
    readonly property bool choosingAccount: account === "" && Greetd.state === GreetdState.Inactive

    Component.onCompleted: Quickshell.watchFiles = false

    function submit(response: string): void {
        if (!Greetd.available)
            return;

        if (choosingAccount) {
            const name = response.trim();
            if (!/^[A-Za-z_][A-Za-z0-9_.@-]*\$?$/.test(name)) {
                feedbackIsError = true;
                feedback = qsTr("Enter your Linux username.");
                return;
            }
            feedbackIsError = false;
            feedback = qsTr("Contacting the login service…");
            account = name;
            deadline.restart();
            Greetd.createSession(name);
        } else if (waitingForResponse && Greetd.state === GreetdState.Authenticating) {
            waitingForResponse = false;
            feedbackIsError = false;
            feedback = qsTr("Checking credentials…");
            deadline.restart();
            Greetd.respond(response);
        }
    }

    function reset(message: string): void {
        deadline.stop();
        waitingForResponse = false;
        account = "";
        feedbackIsError = true;
        feedback = message;
    }

    // A broken socket or abandoned PAM conversation should not leave the greeter frozen.
    // Exiting lets greetd discard the transaction and respawn its default session.
    Timer {
        id: deadline
        interval: 60000
        onTriggered: Qt.quit()
    }

    Connections {
        target: Greetd

        function onAuthMessage(message: string, error: bool, responseRequired: bool, echoResponse: bool): void {
            if (root.account === "" || root.starting)
                return;
            if (responseRequired) {
                root.prompt = message.trim() || qsTr("Authentication response");
                root.secretPrompt = !echoResponse;
                root.waitingForResponse = true;
            }
            root.feedback = responseRequired ? root.prompt : message;
            root.feedbackIsError = error;
            deadline.restart();
        }

        function onAuthFailure(_message: string): void {
            root.reset(qsTr("Sign-in failed. Check your username and try again."));
        }

        function onError(_message: string): void {
            root.reset(qsTr("The login service could not start a session."));
        }

        function onReadyToLaunch(): void {
            if (root.account === "") {
                Qt.quit();
                return;
            }
            root.waitingForResponse = false;
            root.feedback = qsTr("Starting Niri…");
            root.feedbackIsError = false;
            deadline.restart();
            Greetd.launch(["/usr/bin/niri-session"], ["XDG_SESSION_TYPE=wayland",
                          "XDG_CURRENT_DESKTOP=niri", "XDG_SESSION_DESKTOP=niri"], true);
        }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    FloatingWindow {
        title: qsTr("Wedgewood Sign In")
        implicitWidth: 960
        implicitHeight: 640
        fullscreen: true

        AccessView {
            anchors.fill: parent
            timestamp: clock.date
            accountName: root.account || qsTr("Wedgewood")
            subtitle: qsTr("Sign in to Niri")
            promptText: root.choosingAccount ? qsTr("Username") : root.prompt
            actionText: root.choosingAccount ? qsTr("Continue") : qsTr("Sign in")
            secretPrompt: !root.choosingAccount && root.secretPrompt
            acceptingInput: Greetd.available && (root.choosingAccount || root.waitingForResponse)
            actionOnly: !root.choosingAccount && !root.waitingForResponse
            feedback: Greetd.available ? root.feedback : qsTr("The greetd socket is not available.")
            feedbackIsError: !Greetd.available || root.feedbackIsError
            onSubmitted: response => root.submit(response)
            onEditing: {
                if (root.choosingAccount)
                    root.feedback = "";
            }
        }
    }
}
