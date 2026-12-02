pragma Singleton
import QtQuick
import Quickshell

Singleton {
    id: root

    readonly property string appDisplayName: "HyprDeck"
    readonly property string windowTitle: "HyprDeck Settings"
    readonly property string subtitle: "Hyprland Settings"
    readonly property string quickshellDir: "settings"
    readonly property string ipcTarget: "settings"
}
