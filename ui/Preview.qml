pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Rectangle {
    id: root

    required property date timestamp
    property bool lockMode: false
    property string feedback: ""
    property bool feedbackIsError: false

    color: Theme.base

    onLockModeChanged: feedback = ""

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 62
            Layout.leftMargin: 18
            Layout.rightMargin: 18
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                color: Theme.field
                border.color: Theme.line
                radius: 8

                Text {
                    anchors.centerIn: parent
                    text: "W"
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
            }

            Label {
                text: qsTr("Wedgewood")
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }

            Item { Layout.fillWidth: true }

            Pane {
                padding: 3

                background: Rectangle {
                    radius: 10
                    color: Theme.field
                    border.color: Theme.line
                }

                contentItem: RowLayout {
                    spacing: 3

                    ModeButton {
                        objectName: "loginModeButton"
                        text: qsTr("Login")
                        selected: !root.lockMode
                        onClicked: root.lockMode = false
                    }

                    ModeButton {
                        objectName: "lockModeButton"
                        text: qsTr("Lock")
                        selected: root.lockMode
                        onClicked: root.lockMode = true
                    }
                }
            }
        }

        AccessView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            timestamp: root.timestamp
            accountName: qsTr("Demo User")
            lockMode: root.lockMode
            sessions: [qsTr("Wedgewood (Niri)"), qsTr("Niri (default)")]
            feedback: root.feedback
            feedbackIsError: root.feedbackIsError

            onEditing: root.feedback = ""
            onSubmitted: (password, sessionIndex) => {
                root.feedbackIsError = password !== "demo";
                if (root.feedbackIsError) {
                    root.feedback = qsTr("Try the preview password: demo");
                } else if (root.lockMode) {
                    root.feedback = qsTr("Unlocked in preview only.");
                } else if (sessionIndex >= 0) {
                    root.feedback = qsTr("Signed in to %1 (preview only).").arg(sessions[sessionIndex]);
                }
            }
        }

        Label {
            Layout.fillWidth: true
            Layout.preferredHeight: 38
            leftPadding: 14
            rightPadding: 14
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: qsTr("Preview only · Use demo as the password")
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: 12
        }
    }

    component ModeButton: Button {
        id: modeButton

        required property bool selected

        Layout.preferredWidth: 65
        Layout.preferredHeight: 29
        Accessible.checkable: true
        Accessible.checked: selected
        font.family: Theme.fontFamily
        font.pixelSize: 13
        font.weight: selected ? Font.DemiBold : Font.Normal

        contentItem: Text {
            text: modeButton.text
            font: modeButton.font
            color: modeButton.selected ? Theme.base : Theme.text
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }

        background: Rectangle {
            radius: 7
            color: modeButton.selected ? Theme.accent
                   : modeButton.hovered ? Theme.line : "transparent"
            border.color: modeButton.activeFocus ? Theme.text : "transparent"
            border.width: 1
        }
    }
}
