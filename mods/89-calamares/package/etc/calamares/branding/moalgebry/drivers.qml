import QtQuick
import QtQuick.Controls.Basic

Rectangle {
    color: "#e5edef"

    // The page is ours, so its words are ours in both languages. Calamares keeps its
    // own translations inside its libraries and does not read a catalogue from disk at
    // startup, so a page of ours that leaned on qsTr alone would be English for ever.
    readonly property bool arabic: Qt.locale().name.substring(0, 2) === "ar"
    LayoutMirroring.enabled: arabic
    LayoutMirroring.childrenInherit: true

    function onActivate() {
        proprietaryBox.forceActiveFocus(Qt.TabFocusReason)
    }

    // One value carries both answers, because the page hands Calamares a single
    // choice: "proprietary" or "open-source", with "-printers" appended when the
    // vendor printer drivers were ticked as well.
    function choice() {
        var base = proprietaryBox.checked ? "proprietary" : "open-source"
        return printerBox.checked ? base + "-printers" : base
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
                text: arabic ? "تعريفات الرسوميات والواي-فاي" : qsTr("Graphics and Wi-Fi drivers")
                horizontalAlignment: arabic ? Text.AlignRight : Text.AlignLeft
                color: "#16323e"
                font.pixelSize: 22
                font.bold: true
                wrapMode: Text.WordWrap
            }

            CheckBox {
                id: proprietaryBox
                objectName: "installProprietaryDrivers"
                width: parent.width
                text: arabic ? "ثبّت تعريفات الشركة المصنّعة للرسوميات والواي-فاي" : qsTr("Install proprietary drivers for graphics and Wi-Fi")
                checked: config.packageChoice.indexOf("proprietary") === 0
                palette.windowText: "#203946"
                palette.buttonText: "#203946"
                font.pixelSize: 15
                onToggled: config.packageChoice = choice()
            }

            CheckBox {
                id: printerBox
                objectName: "installPrinterDrivers"
                width: parent.width
                // No brackets: in a right-to-left line a closing bracket after a
                // Latin name is drawn where a letter would be, and the row read
                // "Epsong" in the first frame this page was photographed in.
                text: arabic ? "ثبّت تعريفات الطابعات: HP و Brother و Canon و Epson"
                             : qsTr("Install printer drivers: HP, Brother, Canon, Epson")
                checked: config.packageChoice.indexOf("printers") >= 0
                palette.windowText: "#203946"
                palette.buttonText: "#203946"
                font.pixelSize: 15
                onToggled: config.packageChoice = choice()
            }

            Label {
                width: parent.width
                text: arabic ? "هذه التعريفات تأتي من الشركات المصنّعة للعتاد. شيفرتها المصدرية ليست مفتوحة للمراجعة العامة. أوبنتو تختار تعريفات هذا الحاسوب من أرشيفها الموقّع. وقد يلزم تنزيل."
                             : qsTr("These drivers come from the hardware makers. Their source code is not open for public review. Ubuntu selects drivers for this computer from its signed archive. A download may be needed.")
                horizontalAlignment: arabic ? Text.AlignRight : Text.AlignLeft
                color: "#284552"
                font.pixelSize: 14
                wrapMode: Text.WordWrap
            }
            Label {
                width: parent.width
                text: arabic ? "الطابعات الحديثة بتشتغل من غير تعريف. علّم على تعريفات الطابعات لو عندك طابعة قديمة من الشركات دي."
                             : qsTr("A modern printer needs no driver. Tick the printer drivers if yours is an older one from those makers.")
                horizontalAlignment: arabic ? Text.AlignRight : Text.AlignLeft
                color: "#284552"
                font.pixelSize: 14
                wrapMode: Text.WordWrap
            }
            Label {
                width: parent.width
                text: arabic ? "أزل علامة الاختيار لتثبيت التعريفات مفتوحة المصدر فقط."
                             : qsTr("Clear the checkbox to install with open-source drivers only.")
                horizontalAlignment: arabic ? Text.AlignRight : Text.AlignLeft
                color: "#284552"
                font.pixelSize: 14
                wrapMode: Text.WordWrap
            }
        }
    }
}
