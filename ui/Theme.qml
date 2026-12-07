pragma Singleton
import QtQuick

QtObject {
    readonly property string fontFamily: Qt.fontFamilies().includes("SF Pro Display")
                                         ? "SF Pro Display" : "sans-serif"
    readonly property color base: "#10121c"
    readonly property color glass: "#eb111624"
    readonly property color field: "#20273b"
    readonly property color line: "#48536e"
    readonly property color text: "#edf0fb"
    readonly property color muted: "#b2bbd5"
    readonly property color accent: "#a7b9ff"
    readonly property color teal: "#8ed7cb"
    readonly property color red: "#ff9fab"
}
