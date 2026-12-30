import QtQuick
import Quickshell
import Quickshell.Io
import "theme"
import "services"

ShellRoot {
    id: root

    IpcHandler {
        target: "cheatsheet"

        function open() {
            if (shellLoader.item && typeof shellLoader.item.openWindow === "function") {
                shellLoader.item.openWindow();
            }
        }

        function toggle() {
            if (shellLoader.item && typeof shellLoader.item.toggleWindow === "function") {
                shellLoader.item.toggleWindow();
            } else {
                Qt.quit();
            }
        }

        function close() {
            if (shellLoader.item && typeof shellLoader.item.closeWindow === "function") {
                shellLoader.item.closeWindow();
            } else {
                Qt.quit();
            }
        }

        function reload() {
            KeybindData.reload();
        }
    }

    Loader {
        id: shellLoader
        source: "CheatsheetShell.qml"
    }

    Binding {
        target: Deck
        property: "pollEnabled"
        value: !!(shellLoader.item && shellLoader.item.visible)
    }
}
