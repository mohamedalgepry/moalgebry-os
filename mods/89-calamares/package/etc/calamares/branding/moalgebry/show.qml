import QtQuick 2.0;
import calamares.slideshow 1.0;

/* The install page is the one screen a person sits in front of for ten minutes,
   and it was the only white one left in the installer. The white was not the
   page: the slideshow is drawn into a QQuickWidget whose own background is
   white, and no stylesheet reaches inside a QML scene, which is why
   stylesheet.qss left this one area untouched while the page around it was ink.
   A Slide is a box inside that widget - 90% of it, offset down and right - so
   the background belongs on the Presentation, which fills the widget itself.
   The wordmark and the emblem sit centred together in the Slide: a Column keeps
   them from overlapping at any size, which a fixed offset could not promise at
   1024x768. No text is new here: the one line is the product name, as before. */
Presentation
{
    id: presentation

    Rectangle {
        anchors.fill: parent
        color: "#101B20"
    }

    Timer {
        interval: 20000
        repeat: true
        running: true
        onTriggered: presentation.goToNextSlide()
    }

    Slide {
        id: slideBox

        Column {
            anchors.centerIn: parent
            spacing: 24

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Moalgebry"
                color: "#5ff7ff"
                font.pixelSize: 48
            }

            Image {
                anchors.horizontalCenter: parent.horizontalCenter
                source: "logo.png"
                width: Math.min(slideBox.width * 0.35, 220)
                height: width
                fillMode: Image.PreserveAspectFit
            }
        }
    }
}
