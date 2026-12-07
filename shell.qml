import QtQuick
import Quickshell
import "ui"

ShellRoot {
    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    FloatingWindow {
        title: qsTr("Wedgewood Access — Preview")
        implicitWidth: 1000
        implicitHeight: 740
        minimumSize: Qt.size(360, 480)

        Preview {
            anchors.fill: parent
            timestamp: clock.date
        }
    }
}
