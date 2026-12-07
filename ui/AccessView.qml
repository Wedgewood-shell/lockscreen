pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Item {
    id: root

    required property date timestamp
    required property string accountName
    property bool lockMode: false
    property list<string> sessions: []
    property url wallpaper: Qt.resolvedUrl("../assets/blue-hour.svg")
    property string feedback: ""
    property bool feedbackIsError: false
    property string subtitle: lockMode ? qsTr("Session locked") : qsTr("Sign in to your desktop")
    property string promptText: qsTr("Password")
    property string actionText: lockMode ? qsTr("Unlock") : qsTr("Sign in")
    property bool secretPrompt: true
    property bool actionOnly: false
    property bool acceptingInput: true
    property string alternateAction: ""
    // Off when a live wallpaper renders beneath this view (the lock surface is translucent).
    property bool drawBackground: true

    signal alternateRequested()
    signal submitted(string response, int sessionIndex)
    signal editing()

    function clearPassword(): void {
        passwordField.clear();
    }

    function submit(): void {
        if (!root.acceptingInput || (!root.actionOnly && passwordField.length === 0))
            return;
        const response = root.actionOnly ? "" : passwordField.text;
        clearPassword();
        root.submitted(response, root.lockMode ? -1 : sessionChoice.currentIndex);
    }

    onLockModeChanged: clearPassword()
    onAcceptingInputChanged: clearPassword()
    onPromptTextChanged: clearPassword()
    onSecretPromptChanged: clearPassword()

    Rectangle {
        anchors.fill: parent
        visible: root.drawBackground
        color: Theme.base
    }

    Image {
        anchors.fill: parent
        visible: root.drawBackground
        source: root.drawBackground ? root.wallpaper : ""
        sourceSize.width: Math.ceil(Math.max(width, height * 1.6) * Screen.devicePixelRatio)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
    }

    Flickable {
        id: viewport

        anchors.fill: parent
        contentWidth: width
        contentHeight: Math.max(height, stack.implicitHeight + 44)
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        ColumnLayout {
            id: stack

            width: Math.min(352, viewport.width - 32)
            x: Math.round((viewport.width - width) / 2)
            y: Math.round((viewport.contentHeight - height) / 2)
            spacing: 22

            ColumnLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 2

                Label {
                    Layout.alignment: Qt.AlignHCenter
                    text: Qt.formatTime(root.timestamp, "HH:mm")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: viewport.height < 490 ? 66 : 88
                    font.weight: Font.Light
                    font.letterSpacing: -3
                }

                Label {
                    Layout.alignment: Qt.AlignHCenter
                    text: Qt.formatDate(root.timestamp, "dddd, MMMM d")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 16
                }
            }

            Pane {
                Layout.fillWidth: true
                padding: 22

                background: Rectangle {
                    radius: 24
                    color: Theme.glass
                    border.color: Theme.line
                }

                contentItem: ColumnLayout {
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.bottomMargin: 5
                        spacing: 12

                        Rectangle {
                            Layout.preferredWidth: 44
                            Layout.preferredHeight: 44
                            radius: 15
                            color: "#303a5a"
                            border.color: Theme.line

                            Text {
                                anchors.centerIn: parent
                                text: root.accountName.trim().slice(0, 1).toUpperCase()
                                color: Theme.accent
                                font.family: Theme.fontFamily
                                font.weight: Font.DemiBold
                                font.pixelSize: 18
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Label {
                                Layout.fillWidth: true
                                text: root.accountName
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.weight: Font.DemiBold
                                font.pixelSize: 17
                            }

                            Label {
                                objectName: "accessSubtitle"
                                text: root.subtitle
                                textFormat: Text.PlainText
                                color: Theme.muted
                                font.family: Theme.fontFamily
                                font.pixelSize: 13
                            }
                        }
                    }

                    RowLayout {
                        visible: !root.lockMode && sessionChoice.count > 0
                        Layout.fillWidth: true
                        spacing: 12

                        Label {
                            text: qsTr("Session")
                            color: Theme.muted
                            font.family: Theme.fontFamily
                            font.pixelSize: 13
                        }

                        ComboBox {
                            id: sessionChoice
                            objectName: "sessionChoice"

                            Layout.fillWidth: true
                            Layout.preferredHeight: 36
                            model: root.sessions
                            Accessible.name: qsTr("Desktop session")
                            font.family: Theme.fontFamily
                            font.pixelSize: 13
                            palette.buttonText: Theme.text
                            palette.text: Theme.text
                            palette.base: Theme.field
                            palette.window: Theme.field
                            palette.mid: Theme.line
                            palette.dark: Theme.muted
                            palette.highlight: Theme.line
                            palette.highlightedText: Theme.text

                            background: Rectangle {
                                radius: 9
                                color: Theme.field
                                border.color: sessionChoice.activeFocus ? Theme.accent : Theme.line
                            }
                        }
                    }

                    TextField {
                        id: passwordField
                        objectName: "passwordField"

                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        leftPadding: 13
                        rightPadding: 13
                        visible: !root.actionOnly
                        enabled: root.acceptingInput
                        focus: true
                        activeFocusOnTab: true
                        placeholderText: root.promptText
                        Accessible.name: placeholderText
                        echoMode: root.secretPrompt ? TextInput.Password : TextInput.Normal
                        inputMethodHints: (root.secretPrompt ? Qt.ImhHiddenText | Qt.ImhSensitiveData : Qt.ImhNone)
                                          | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                        onEnabledChanged: {
                            if (enabled && visible)
                                forceActiveFocus();
                        }
                        onVisibleChanged: {
                            if (enabled && visible)
                                forceActiveFocus();
                        }
                        Component.onCompleted: {
                            if (enabled && visible)
                                forceActiveFocus();
                        }
                        color: Theme.text
                        placeholderTextColor: Theme.muted
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.base
                        font.family: Theme.fontFamily
                        font.pixelSize: 14
                        selectByMouse: true
                        onAccepted: root.submit()
                        onTextEdited: root.editing()

                        background: Rectangle {
                            radius: 11
                            color: Theme.field
                            border.color: passwordField.activeFocus ? Theme.accent : Theme.line
                        }
                    }

                    Button {
                        id: submitButton
                        objectName: "submitButton"

                        Layout.fillWidth: true
                        Layout.preferredHeight: 42
                        text: root.actionText
                        enabled: root.acceptingInput && (root.actionOnly || passwordField.length > 0)
                        focus: root.actionOnly
                        font.family: Theme.fontFamily
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        onClicked: root.submit()

                        contentItem: Text {
                            text: submitButton.text
                            font: submitButton.font
                            color: submitButton.enabled ? Theme.base : Theme.muted
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }

                        background: Rectangle {
                            radius: 11
                            color: !submitButton.enabled ? "#2b3550"
                                   : submitButton.down ? "#879ce8"
                                   : submitButton.hovered ? "#bdcaff" : Theme.accent
                            border.color: submitButton.activeFocus ? Theme.text : "transparent"
                            border.width: 2
                        }
                    }

                    Button {
                        id: alternateButton
                        objectName: "alternateButton"
                        Layout.alignment: Qt.AlignHCenter
                        visible: root.alternateAction !== ""
                        text: root.alternateAction
                        flat: true
                        palette.buttonText: Theme.accent
                        palette.button: Theme.field
                        palette.mid: Theme.line
                        onClicked: root.alternateRequested()
                    }

                    Label {
                        id: feedbackLabel
                        objectName: "feedback"

                        Layout.fillWidth: true
                        Layout.minimumHeight: 17
                        text: root.feedback
                        textFormat: Text.PlainText
                        color: root.feedbackIsError ? Theme.red : Theme.teal
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        onTextChanged: {
                            if (feedbackLabel.text.length > 0)
                                feedbackLabel.Accessible.announce(feedbackLabel.text);
                        }
                    }
                }
            }
        }
    }
}
