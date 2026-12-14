import QtQuick 2.0;
import calamares.slideshow 1.0;

Presentation
{
    id: presentation
    Timer {
        interval: 20000
        repeat: true
        running: true
        onTriggered: presentation.goToNextSlide()
    }
    Slide { Text { text: "Moalgebry"; color: "#5ff7ff"; font.pixelSize: 48 } }
}
