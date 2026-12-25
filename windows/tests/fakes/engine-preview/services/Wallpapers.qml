pragma Singleton
import QtQuick

QtObject {
    property var previews: ({})
    function enginePreviewForScreen(screen): string { return previews[screen?.name] ?? ""; }
}