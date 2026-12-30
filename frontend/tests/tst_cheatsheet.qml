import QtQuick
import QtTest
import "../components/ShortcutGrouping.js" as ShortcutGrouping

TestCase {
    name: "CheatsheetGroupingTests"

    function _sampleBinds() {
        var binds = [
            {
                id: "sp1",
                modifiers: ["SUPER", "SHIFT"],
                key: "S",
                category: "Apps",
                description_effective: { text: "Screenshot region (Spectacle)", source: "derived" },
                dispatcher: { path: "exec_cmd", arg_summary: "/home/delata/.local/bin/spectacle-hypr -r" },
                submap: ""
            },
            {
                id: "app1",
                modifiers: ["SUPER"],
                key: "grave",
                category: "Apps",
                description_effective: { text: "Open terminal (kitty)", source: "derived" },
                dispatcher: { path: "exec_cmd", arg_summary: "kitty" },
                submap: ""
            },
            {
                id: "app2",
                modifiers: ["SUPER"],
                key: "R",
                category: "Apps",
                description_effective: { text: "Open terminal (kitty)", source: "derived" },
                dispatcher: { path: "exec_cmd", arg_summary: "kitty -e nvim" },
                submap: ""
            },
            {
                id: "app3",
                modifiers: ["ALT"],
                key: "Space",
                category: "System",
                description_effective: { text: "Toggle app launcher", source: "derived" },
                dispatcher: { path: "exec_cmd", arg_summary: "quickshell ipc call launcher toggle" },
                submap: ""
            },
            {
                id: "win1",
                modifiers: ["SUPER"],
                key: "X",
                category: "Windows",
                description_effective: { text: "Close active window", source: "derived" },
                dispatcher: { path: "window.close", arg_summary: "" },
                submap: ""
            },
            {
                id: "win2",
                modifiers: ["ALT"],
                key: "left",
                category: "Other",
                description_effective: { text: "Move focus left", source: "derived" },
                dispatcher: { path: "focus", arg_summary: "direction=left" },
                submap: ""
            },
            {
                id: "sys1",
                modifiers: ["SUPER", "SHIFT"],
                key: "L",
                category: "System",
                description_effective: { text: "Run /home/delata/.local/bin/quickshell-lock", source: "derived" },
                dispatcher: { path: "exec_cmd", arg_summary: "/home/delata/.local/bin/quickshell-lock" },
                submap: ""
            },
            {
                id: "med1",
                modifiers: [],
                key: "XF86AudioRaiseVolume",
                category: "Media & Hardware",
                description_effective: { text: "Increase volume (+5%)", source: "derived" },
                dispatcher: { path: "exec_cmd", arg_summary: "quickshell ipc call osd volumeUp 5" },
                submap: ""
            },
            {
                id: "mouse1",
                modifiers: ["SUPER"],
                key: "mouse:272",
                key_kind: "mouse_button",
                category: "Mouse",
                description_effective: { text: "Drag window", source: "derived" },
                dispatcher: { path: "window.drag", arg_summary: "" },
                submap: ""
            }
        ];

        // Add 10 numbered workspace switch binds (1..0)
        var digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"];
        for (var i = 0; i < digits.length; i++) {
            binds.push({
                id: "ws_s_" + digits[i],
                modifiers: ["SUPER"],
                key: digits[i],
                category: "Other",
                description_effective: { text: "Switch to workspace " + (i + 1), source: "derived" },
                dispatcher: { path: "focus", arg_summary: "workspace=" + (i + 1) },
                submap: ""
            });
        }
        return binds;
    }

    function test_priorityOrderingAndColumns() {
        var res = ShortcutGrouping.buildCheatsheetColumns(_sampleBinds(), "");

        // Priority order: Apps & Launchers first, Window Management second, Workspaces third, Spectacle NOT first!
        compare(res.groups[0].id, "apps");
        compare(res.groups[1].id, "windows");
        compare(res.groups[2].id, "workspaces");

        // Top-left is Apps & Launchers, top-right is Window Management
        compare(res.leftGroups[0].id, "apps");
        compare(res.rightGroups[0].id, "windows");

        // 10 workspace binds collapsed into 1 crisp range row
        compare(res.groups[2].count, 1);
        compare(res.groups[2].items[0].description, "Switch to workspace 1–10");
        compare(res.groups[2].items[0].keys[0].label, "Super");
        compare(res.groups[2].items[0].keys[1].label, "1–0");
    }

    function test_humanizationKeyLabelsAndSearch() {
        var res = ShortcutGrouping.buildCheatsheetColumns(_sampleBinds(), "");

        // Neovim humanized from kitty -e nvim
        var apps = res.groups[0].items;
        var hasNeovim = false;
        var hasLauncher = false;
        for (var i = 0; i < apps.length; i++) {
            if (apps[i].description === "Open Neovim") hasNeovim = true;
            if (apps[i].description === "App launcher") hasLauncher = true;
        }
        verify(hasNeovim);
        verify(hasLauncher);

        // Lock screen humanized from raw script path
        var lockSearch = ShortcutGrouping.buildCheatsheetColumns(_sampleBinds(), "lock screen");
        compare(lockSearch.totalVisible, 1);
        compare(lockSearch.groups[0].id, "system");
        compare(lockSearch.groups[0].items[0].description, "Lock screen");

        // Focus left arrow label & classified under Window Management (not Other)
        var leftSearch = ShortcutGrouping.buildCheatsheetColumns(_sampleBinds(), "focus left");
        compare(leftSearch.totalVisible, 1);
        compare(leftSearch.groups[0].id, "windows");
        compare(leftSearch.groups[0].items[0].keys[0].label, "Alt");
        compare(leftSearch.groups[0].items[0].keys[1].label, "←");

        // Individual workspace number still matches collapsed row
        var ws5 = ShortcutGrouping.buildCheatsheetColumns(_sampleBinds(), "workspace 5");
        compare(ws5.totalVisible, 1);
        compare(ws5.groups[0].id, "workspaces");

        // XF86 OSD volume classified under Media & Brightness
        var vol = ShortcutGrouping.buildCheatsheetColumns(_sampleBinds(), "volume");
        compare(vol.totalVisible, 1);
        compare(vol.groups[0].id, "media");
        compare(vol.groups[0].items[0].keys[0].label, "Vol +");
    }
}
