pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"
import "../theme/ThemeLogic.js" as ThemeLogic

Singleton {
    id: root

    property var installedFonts: [Deck.defaultFontFamily]
    property bool loading: false
    property bool loaded: false
    property string error: ""

    function ensureLoaded() {
        if (!root.loaded && !root.loading) {
            reload();
        }
    }

    function reload() {
        if (listProc.running) return;
        root.loading = true;
        root.error = "";
        listProc.running = true;
    }

    Process {
        id: listProc
        command: ["fc-list", "--format=%{family[0]}\n"]
        stdout: StdioCollector { id: listOut; waitForEnd: true }
        stderr: StdioCollector { id: listErr; waitForEnd: true }
        onExited: function(code, status) {
            root.loading = false;
            root.loaded = true;
            if (code !== 0) {
                root.error = (listErr.text || "").trim() || ("Failed to scan system fonts (exit " + code + ").");
                root.installedFonts = ThemeLogic.parseFontList("", [
                    Deck.defaultFontFamily,
                    Deck.fontFamily,
                    "monospace",
                    "sans-serif",
                    "serif"
                ]);
                return;
            }
            var parsed = ThemeLogic.parseFontList(listOut.text || "", [
                Deck.defaultFontFamily,
                Deck.fontFamily
            ]);
            if (parsed.length === 0) {
                parsed = [Deck.defaultFontFamily, "monospace", "sans-serif", "serif"];
            }
            root.installedFonts = parsed;
        }
    }
}
