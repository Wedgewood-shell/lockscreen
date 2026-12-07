pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtTest
import "../ui"

Item {
    id: host

    width: 900
    height: 680

    Component {
        id: previewComponent
        Preview {
            anchors.fill: parent
            timestamp: new Date(2025, 11, 7, 18, 42)
        }
    }

    TestCase {
        name: "AccessPreview"
        when: windowShown

        property Preview preview
        property TextField password
        property ComboBox session
        property Button submit
        property Label feedback

        function init() {
            preview = createTemporaryObject(previewComponent, host) as Preview;
            verify(preview);
            password = findChild(preview, "passwordField") as TextField;
            session = findChild(preview, "sessionChoice") as ComboBox;
            submit = findChild(preview, "submitButton") as Button;
            feedback = findChild(preview, "feedback") as Label;
            tryCompare(session, "visible", true);
        }

        function test_loginUsesSelectedSession() {
            compare(submit.text, "Sign in");
            compare(submit.enabled, false);
            compare(password.echoMode, TextInput.Password);
            session.currentIndex = 1;
            password.text = "demo";
            mouseClick(submit);
            compare(feedback.text, "Signed in to Niri (default) (preview only).");
            compare(password.text, "");
        }

        function test_switchClearsPasswordAndHidesSession() {
            password.text = "demo";
            mouseClick(findChild(preview, "lockModeButton"));
            compare(session.visible, false);
            compare(password.text, "");
            compare(submit.text, "Unlock");
            compare(submit.enabled, false);

            password.text = "demo";
            password.forceActiveFocus();
            keyClick(Qt.Key_Return);
            compare(feedback.text, "Unlocked in preview only.");
            compare(password.text, "");

            mouseClick(findChild(preview, "loginModeButton"));
            compare(session.visible, true);
            compare(feedback.text, "");
        }

        function test_rejectsWrongDemoPassword() {
            password.text = "wrong";
            mouseClick(submit);
            compare(feedback.text, "Try the preview password: demo");
            verify(preview.feedbackIsError);
            compare(password.text, "");

            password.forceActiveFocus();
            keyClick(Qt.Key_D);
            compare(feedback.text, "");
        }
    }
}
