import QtQuick

QtObject {
    id: root

    function pairedDevices(devices) {
        var list = devices || [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].paired) {
                out.push(list[i]);
            }
        }
        return out;
    }

    function discoveredDevices(devices) {
        var list = devices || [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
            if (list[i] && !list[i].paired) {
                out.push(list[i]);
            }
        }
        return out;
    }

    function destructiveConsequence(action, device, safety) {
        var act = String(action || "").toLowerCase();
        var s = safety || ({});
        if (act === "power_off") {
            if (s.disconnecting_default_audio && s.default_audio_name) {
                return "This will cut the audio playing on " + s.default_audio_name + ".";
            }
            if (s.powering_off_disconnects) {
                var names = (s.connected_names || []).join(", ");
                return "This will disconnect active Bluetooth devices" + (names ? (" (" + names + ")") : "") + ".";
            }
            return "";
        }
        if (act === "disconnect") {
            if (device && device.connected && device.is_default_sink) {
                return "This will cut the audio playing on " + (device.alias || device.name || device.address) + ".";
            }
            return "";
        }
        if (act === "remove") {
            var label = device ? (device.alias || device.name || device.address) : "this device";
            if (device && device.connected && device.is_default_sink) {
                return "This will cut the audio playing on " + label + " and remove its pairing.";
            }
            return "Remove " + label + "? You will need to pair it again to reconnect.";
        }
        return "";
    }

    function needsConfirm(action, device, safety) {
        return destructiveConsequence(action, device, safety).length > 0;
    }

    function rssiLabel(rssi) {
        if (rssi === undefined || rssi === null) return "";
        return String(rssi) + " dBm";
    }

    function adapterSubtitle(controller, showDetails) {
        if (!controller) {
            return "Bluetooth controller, paired devices, and scanning.";
        }
        var label = "Adapter: " + String(controller.alias || "hci0");
        if (showDetails && controller.address) {
            label += " (" + String(controller.address) + ")";
        }
        return label;
    }

    // BlueZ Device1.Icon values: phone, computer, audio-headset, audio-headphones, audio-card,
    // input-keyboard, input-mouse, input-gaming, input-tablet, modem, printer, camera-photo, ...
    function deviceKind(device) {
        if (!device) return "device";
        var ic = String(device.icon || "").toLowerCase();
        var nm = String(device.alias || device.name || "").toLowerCase();
        if (ic === "phone") return "phone";
        if (ic === "computer") return "computer";
        if (ic === "audio-headset") return "headset";
        if (ic === "audio-headphones") return "headphones";
        if (ic === "audio-card") return "speaker";
        if (ic === "input-keyboard") return "keyboard";
        if (ic === "input-mouse") return "mouse";
        if (ic === "input-gaming") return "gamepad";
        if (ic === "input-tablet") return "tablet";
        if (ic === "printer") return "printer";
        if (ic.indexOf("camera") === 0) return "camera";
        if (/watch|band|fit/.test(nm)) return "watch";
        if (/speaker|soundbar|boom|jbl|echo/.test(nm)) return "speaker";
        if (/buds|airpods|headphone|headset/.test(nm)) return "headphones";
        if (device.is_audio) return "speaker";
        return "device";
    }

    function deviceKindLabel(device) {
        var k = deviceKind(device);
        var labels = {
            phone: "Phone", computer: "Computer", headset: "Headset", headphones: "Headphones",
            speaker: "Speaker", keyboard: "Keyboard", mouse: "Mouse", gamepad: "Game controller",
            tablet: "Tablet", printer: "Printer", camera: "Camera", watch: "Wearable", device: "Device"
        };
        return labels[k] || "Device";
    }

    function deviceKindIcon(device) {
        var icons = {
            phone: String.fromCodePoint(0xF011C), computer: String.fromCodePoint(0xF0322), headset: String.fromCodePoint(0xF02CE), headphones: String.fromCodePoint(0xF02CB),
            speaker: String.fromCodePoint(0xF04C3), keyboard: String.fromCodePoint(0xF030C), mouse: String.fromCodePoint(0xF037D), gamepad: String.fromCodePoint(0xF02D7),
            tablet: String.fromCodePoint(0xF04F6), printer: String.fromCodePoint(0xF042A), camera: String.fromCodePoint(0xF0100), watch: String.fromCodePoint(0xF0589),
            device: String.fromCodePoint(0xF00AF)
        };
        return icons[deviceKind(device)] || icons.device;
    }

    function pairedDeviceSubtitle(device, showDetails) {
        if (!device) return "";
        var parts = [device.is_audio ? "Audio" : "Paired device"];
        if (showDetails && device.address) {
            parts.push(String(device.address));
        }
        return parts.join(" · ");
    }

    function discoveredDeviceSubtitle(device, showDetails) {
        if (!device) return "";
        var parts = [];
        var rssiTxt = rssiLabel(device.rssi);
        if (rssiTxt.length > 0) parts.push(rssiTxt);
        if (showDetails && device.address) parts.push(String(device.address));
        if (parts.length === 0) return "Nearby device";
        return parts.join(" · ");
    }
}
