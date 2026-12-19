import QtQuick
import QtQuick.Controls.Basic

Rectangle {
    color: "#e5edef"

    function onActivate() {
        proprietaryBox.forceActiveFocus(Qt.TabFocusReason)
    }

    Rectangle {
        id: card
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 22
        height: body.implicitHeight + 36
        color: "#f8fbfc"
        border.color: "#bfd0d6"
        radius: 9

        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 18
            spacing: 10

            Label {
                width: parent.width
                text: qsTr("Graphics and Wi-Fi drivers")
                color: "#16323e"
                font.pixelSize: 22
                font.bold: true
                wrapMode: Text.WordWrap
            }

            CheckBox {
                id: proprietaryBox
                objectName: "installProprietaryDrivers"
                width: parent.width
                text: qsTr("Install proprietary drivers for graphics and Wi-Fi")
                checked: config.packageChoice === "proprietary"
                palette.windowText: "#203946"
                palette.buttonText: "#203946"
                font.pixelSize: 15
                onToggled: config.packageChoice = checked ? "proprietary" : "open-source"
            }

            Label {
                width: parent.width
                text: qsTr("These drivers come from the hardware makers. Their source code is not open for public review. Ubuntu selects drivers for this computer from its signed archive. A download may be needed.")
                color: "#284552"
                font.pixelSize: 14
                wrapMode: Text.WordWrap
            }
            Label {
                width: parent.width
                text: qsTr("Clear the checkbox to install with open-source drivers only.")
                color: "#284552"
                font.pixelSize: 14
                wrapMode: Text.WordWrap
            }
        }
    }
}
