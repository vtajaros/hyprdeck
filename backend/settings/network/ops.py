"""NetworkManager live operations via `nmcli` with UUID addressing, readback, and password safety."""

from __future__ import annotations

import os
import shutil
import tempfile
import time
from typing import Any, Callable

from backend.core.live_cmd import DEFAULT_LIVE_CMD_TIMEOUT_SECONDS, LiveRunner, run_live_cmd
from backend.settings.network.state import (
    VALID_IPV4_METHODS,
    VALID_IPV6_METHODS,
    get_connection_profile,
    get_network_state,
    nmcli_env,
    split_nmcli_terse_line,
    validate_cidr_list,
    validate_dns_list,
    validate_dns_search_list,
    validate_gateway,
    validate_iface_name,
    validate_ip_list,
    validate_mtu,
    validate_uuid,
)

VALID_METERED_VALUES = frozenset({"yes", "no", "unknown"})
DEFAULT_CONNECT_WAIT_SECONDS = 15.0


def _fail(error: str, before: Any = None, after: Any = None, **extra: Any) -> dict[str, Any]:
    out: dict[str, Any] = {"ok": False, "before": before, "after": after, "error": error}
    out.update(extra)
    return out


def _find_connection(state: dict[str, Any], uuid: str) -> dict[str, Any] | None:
    for c in state.get("connections", []):
        if isinstance(c, dict) and c.get("uuid") == uuid:
            return c
    return None


def _find_device(state: dict[str, Any], name: str) -> dict[str, Any] | None:
    for d in state.get("devices", []):
        if isinstance(d, dict) and d.get("name") == name:
            return d
    return None


def _read_connection_fields(
    uuid: str,
    fields: list[str],
    *,
    runner: LiveRunner | None,
    timeout: float,
) -> dict[str, str] | None:
    res = run_live_cmd(
        ["nmcli", "-t", "-f", ",".join(fields), "connection", "show", "uuid", uuid],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return None
    out: dict[str, str] = {}
    for line in res.out.splitlines():
        if not line.strip():
            continue
        parts = split_nmcli_terse_line(line)
        if len(parts) >= 2:
            out[parts[0].strip()] = ":".join(parts[1:]).strip() if len(parts) > 2 else parts[1].strip()
    return out


def _sanitize_error(msg: str, secret: str | None) -> str:
    if not secret:
        return msg
    return msg.replace(secret, "***")


def set_wifi_enabled(
    enabled: bool,
    *,
    runner: LiveRunner | None = None,
    timeout: float = DEFAULT_LIVE_CMD_TIMEOUT_SECONDS,
) -> dict[str, Any]:
    if not isinstance(enabled, bool):
        return _fail(f"enabled must be bool, got {enabled!r}.")

    before_state = get_network_state(runner=runner, timeout=timeout)
    if not before_state.get("available"):
        return _fail(before_state.get("error") or "NetworkManager unavailable.")

    before_gen = before_state["general"]
    if not before_gen.get("wifi_hw_enabled"):
        return _fail("Wi-Fi hardware is disabled.", before=before_gen)

    res = run_live_cmd(
        ["nmcli", "radio", "wifi", "on" if enabled else "off"],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli radio wifi failed (rc={res.rc})", before=before_gen)

    after_state = get_network_state(runner=runner, timeout=timeout)
    if not after_state.get("available"):
        return _fail(after_state.get("error") or "NetworkManager unavailable during readback.", before=before_gen)

    after_gen = after_state["general"]
    if bool(after_gen.get("wifi_enabled")) is not enabled:
        return _fail(
            f"Wi-Fi readback mismatch: expected {enabled}, got {after_gen.get('wifi_enabled')}.",
            before=before_gen,
            after=after_gen,
        )
    return {"ok": True, "before": before_gen, "after": after_gen, "error": None}


def rescan(
    *,
    runner: LiveRunner | None = None,
    timeout: float = 10.0,
) -> dict[str, Any]:
    before_state = get_network_state(runner=runner, timeout=timeout)
    if not before_state.get("available"):
        return _fail(before_state.get("error") or "NetworkManager unavailable.")
    if not before_state.get("has_wifi_device"):
        return _fail("No Wi-Fi device present.", before=before_state)
    if not before_state["general"].get("wifi_enabled"):
        return _fail("Wi-Fi is disabled.", before=before_state)

    res = run_live_cmd(
        ["nmcli", "device", "wifi", "rescan"],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli device wifi rescan failed (rc={res.rc})", before=before_state)

    after_state = get_network_state(runner=runner, timeout=timeout)
    if not after_state.get("available"):
        return _fail(after_state.get("error") or "NetworkManager unavailable after rescan.", before=before_state)
    return {
        "ok": True,
        "before": {"wifi_count": len(before_state.get("wifi_networks", []))},
        "after": {"wifi_count": len(after_state.get("wifi_networks", [])), "wifi_networks": after_state.get("wifi_networks", [])},
        "error": None,
    }


def connect_saved(
    uuid: str,
    *,
    wait_timeout: float = DEFAULT_CONNECT_WAIT_SECONDS,
    sleep_fn: Callable[[float], None] = time.sleep,
    runner: LiveRunner | None = None,
) -> dict[str, Any]:
    try:
        norm_uuid = validate_uuid(uuid)
    except ValueError as exc:
        return _fail(str(exc))

    before_state = get_network_state(runner=runner)
    if not before_state.get("available"):
        return _fail(before_state.get("error") or "NetworkManager unavailable.")

    before_conn = _find_connection(before_state, norm_uuid)
    if before_conn is None:
        return _fail(f"Unknown connection UUID: {norm_uuid}")

    res = run_live_cmd(
        ["nmcli", "connection", "up", "uuid", norm_uuid],
        timeout=max(5.0, float(wait_timeout)),
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(
            res.err.strip() or f"nmcli connection up failed (rc={res.rc})",
            before=before_conn,
            timed_out=res.timed_out,
        )

    deadline = time.monotonic() + max(0.5, float(wait_timeout))
    after_conn = None
    while True:
        after_state = get_network_state(runner=runner)
        if after_state.get("available"):
            after_conn = _find_connection(after_state, norm_uuid)
            if after_conn and after_conn.get("active"):
                return {"ok": True, "before": before_conn, "after": after_conn, "error": None}
        if time.monotonic() >= deadline:
            break
        sleep_fn(0.5)

    return _fail(
        f"Timed out waiting for connection {norm_uuid} to become active.",
        before=before_conn,
        after=after_conn,
        timed_out=True,
    )


def disconnect(
    device: str,
    *,
    confirm: bool = False,
    runner: LiveRunner | None = None,
    timeout: float = 10.0,
) -> dict[str, Any]:
    try:
        dev_name = validate_iface_name(device)
    except ValueError as exc:
        return _fail(str(exc))

    before_state = get_network_state(runner=runner, timeout=timeout)
    if not before_state.get("available"):
        return _fail(before_state.get("error") or "NetworkManager unavailable.")

    before_dev = _find_device(before_state, dev_name)
    if before_dev is None:
        return _fail(f"Unknown network device: {dev_name}")

    if before_dev.get("would_cut_current_session") and not confirm:
        return _fail(
            f"Disconnecting {dev_name} would cut your current active session; confirmation required.",
            before=before_dev,
            requires_confirm=True,
        )

    if dev_name.startswith("-") or any(c in dev_name for c in ("\n", "\r", "\x00")):
        return _fail(f"Invalid device name: {dev_name!r}")

    res = run_live_cmd(
        ["nmcli", "device", "disconnect", dev_name],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli device disconnect failed (rc={res.rc})", before=before_dev)

    after_state = get_network_state(runner=runner, timeout=timeout)
    if not after_state.get("available"):
        return _fail(after_state.get("error") or "NetworkManager unavailable during readback.", before=before_dev)

    after_dev = _find_device(after_state, dev_name)
    if after_dev and after_dev.get("is_active"):
        return _fail(
            f"Disconnect readback mismatch for {dev_name}: still connected.",
            before=before_dev,
            after=after_dev,
        )
    return {"ok": True, "before": before_dev, "after": after_dev, "error": None}


def connect_new_wifi(
    ssid: str,
    *,
    security: str = "",
    password: str | None = None,
    wait_timeout: float = DEFAULT_CONNECT_WAIT_SECONDS,
    sleep_fn: Callable[[float], None] = time.sleep,
    runner: LiveRunner | None = None,
) -> dict[str, Any]:
    if not isinstance(ssid, str) or not ssid:
        return _fail("SSID must be a non-empty string.")
    if ssid.startswith("-") or any(c in ssid for c in ("\n", "\r", "\x00")):
        return _fail("SSID contains invalid characters.")
    if password is not None:
        if not isinstance(password, str) or any(c in password for c in ("\n", "\r", "\x00")):
            return _fail("Password contains invalid control characters.")

    before_state = get_network_state(runner=runner)
    if not before_state.get("available"):
        return _fail(before_state.get("error") or "NetworkManager unavailable.")
    if not before_state.get("has_wifi_device"):
        return _fail("No Wi-Fi device present.")
    if not before_state["general"].get("wifi_enabled"):
        return _fail("Wi-Fi is disabled.")

    known = {w.get("ssid"): w for w in before_state.get("wifi_networks", []) if w.get("ssid")}
    if known and ssid not in known:
        return _fail(f"Unknown SSID: {ssid}")

    before_wifi = known.get(ssid)
    tmp_dir: str | None = None
    try:
        argv = ["nmcli", "device", "wifi", "connect", ssid]
        if password is not None and len(password) > 0:
            tmp_dir = tempfile.mkdtemp(prefix="hks_nm_")
            os.chmod(tmp_dir, 0o700)
            pw_path = os.path.join(tmp_dir, "passwd")
            fd = os.open(pw_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            try:
                key_name = "802-11-wireless-security.wep-key0" if "wep" in (security or "").lower() else "802-11-wireless-security.psk"
                os.write(fd, f"{key_name}:{password}\n".encode("utf-8"))
            finally:
                os.close(fd)
            argv.extend(["passwd-file", pw_path])

        res = run_live_cmd(
            argv,
            timeout=max(5.0, float(wait_timeout)),
            runner=runner,
            env=nmcli_env(),
        )
    finally:
        if tmp_dir is not None:
            shutil.rmtree(tmp_dir, ignore_errors=True)

    if not res.ok:
        raw_msg = (res.err or "").strip() or (res.out or "").strip() or f"Wi-Fi connect failed (rc={res.rc})"
        err = _sanitize_error(raw_msg, password)
        return _fail(err, before=before_wifi, timed_out=res.timed_out)

    deadline = time.monotonic() + max(0.5, float(wait_timeout))
    after_wifi = None
    while True:
        after_state = get_network_state(runner=runner)
        if after_state.get("available"):
            after_wifi = next((w for w in after_state.get("wifi_networks", []) if w.get("ssid") == ssid), None)
            if after_wifi and after_wifi.get("in_use"):
                return {"ok": True, "before": before_wifi, "after": after_wifi, "error": None}
            if any(c.get("name") == ssid and c.get("active") for c in after_state.get("connections", [])):
                return {"ok": True, "before": before_wifi, "after": after_wifi, "error": None}
        if time.monotonic() >= deadline:
            break
        sleep_fn(0.5)

    return _fail(
        f"Timed out waiting for Wi-Fi connection to {ssid}.",
        before=before_wifi,
        after=after_wifi,
        timed_out=True,
    )


def forget(
    uuid: str,
    *,
    confirm: bool = False,
    runner: LiveRunner | None = None,
    timeout: float = 10.0,
) -> dict[str, Any]:
    try:
        norm_uuid = validate_uuid(uuid)
    except ValueError as exc:
        return _fail(str(exc))

    before_state = get_network_state(runner=runner, timeout=timeout)
    if not before_state.get("available"):
        return _fail(before_state.get("error") or "NetworkManager unavailable.")

    before_conn = _find_connection(before_state, norm_uuid)
    if before_conn is None:
        return _fail(f"Unknown connection UUID: {norm_uuid}")

    if before_conn.get("would_cut_current_session") and not confirm:
        return _fail(
            f"Forgetting {before_conn.get('name', norm_uuid)} would cut your current active session; confirmation required.",
            before=before_conn,
            requires_confirm=True,
        )

    res = run_live_cmd(
        ["nmcli", "connection", "delete", "uuid", norm_uuid],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli connection delete failed (rc={res.rc})", before=before_conn)

    after_state = get_network_state(runner=runner, timeout=timeout)
    if not after_state.get("available"):
        return _fail(after_state.get("error") or "NetworkManager unavailable during readback.", before=before_conn)

    after_conn = _find_connection(after_state, norm_uuid)
    if after_conn is not None:
        return _fail(f"Delete readback mismatch: {norm_uuid} still present.", before=before_conn, after=after_conn)
    return {"ok": True, "before": before_conn, "after": None, "error": None}


def set_autoconnect(
    uuid: str,
    enabled: bool,
    *,
    runner: LiveRunner | None = None,
    timeout: float = DEFAULT_LIVE_CMD_TIMEOUT_SECONDS,
) -> dict[str, Any]:
    if not isinstance(enabled, bool):
        return _fail(f"enabled must be bool, got {enabled!r}.")
    try:
        norm_uuid = validate_uuid(uuid)
    except ValueError as exc:
        return _fail(str(exc))

    before_fields = _read_connection_fields(norm_uuid, ["connection.uuid", "connection.autoconnect"], runner=runner, timeout=timeout)
    if before_fields is None:
        return _fail(f"Unknown connection UUID: {norm_uuid}")

    target_str = "yes" if enabled else "no"
    res = run_live_cmd(
        ["nmcli", "connection", "modify", "uuid", norm_uuid, "connection.autoconnect", target_str],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli connection modify failed (rc={res.rc})", before=before_fields)

    after_fields = _read_connection_fields(norm_uuid, ["connection.uuid", "connection.autoconnect"], runner=runner, timeout=timeout)
    if after_fields is None:
        return _fail(f"Connection {norm_uuid} vanished during readback.", before=before_fields)
    if after_fields.get("connection.autoconnect", "").lower() != target_str:
        return _fail(
            f"Autoconnect readback mismatch: expected {target_str!r}, got {after_fields.get('connection.autoconnect')!r}.",
            before=before_fields,
            after=after_fields,
        )
    return {"ok": True, "before": before_fields, "after": after_fields, "error": None}


def set_metered(
    uuid: str,
    value: str,
    *,
    runner: LiveRunner | None = None,
    timeout: float = DEFAULT_LIVE_CMD_TIMEOUT_SECONDS,
) -> dict[str, Any]:
    try:
        norm_uuid = validate_uuid(uuid)
    except ValueError as exc:
        return _fail(str(exc))
    val = str(value).strip().lower()
    if val not in VALID_METERED_VALUES:
        return _fail(f"Metered value must be yes, no, or unknown, got {value!r}.")

    before_fields = _read_connection_fields(norm_uuid, ["connection.uuid", "connection.metered"], runner=runner, timeout=timeout)
    if before_fields is None:
        return _fail(f"Unknown connection UUID: {norm_uuid}")

    res = run_live_cmd(
        ["nmcli", "connection", "modify", "uuid", norm_uuid, "connection.metered", val],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli connection modify failed (rc={res.rc})", before=before_fields)

    after_fields = _read_connection_fields(norm_uuid, ["connection.uuid", "connection.metered"], runner=runner, timeout=timeout)
    if after_fields is None:
        return _fail(f"Connection {norm_uuid} vanished during readback.", before=before_fields)
    if after_fields.get("connection.metered", "").lower() != val:
        return _fail(
            f"Metered readback mismatch: expected {val!r}, got {after_fields.get('connection.metered')!r}.",
            before=before_fields,
            after=after_fields,
        )
    return {"ok": True, "before": before_fields, "after": after_fields, "error": None}


def set_ipv4_dns(
    uuid: str,
    servers: Any,
    *,
    runner: LiveRunner | None = None,
    timeout: float = DEFAULT_LIVE_CMD_TIMEOUT_SECONDS,
) -> dict[str, Any]:
    try:
        norm_uuid = validate_uuid(uuid)
        ips = validate_ip_list(servers)
    except ValueError as exc:
        return _fail(str(exc))

    before_fields = _read_connection_fields(norm_uuid, ["connection.uuid", "ipv4.dns", "ipv4.ignore-auto-dns"], runner=runner, timeout=timeout)
    if before_fields is None:
        return _fail(f"Unknown connection UUID: {norm_uuid}")

    dns_arg = ",".join(ips) if ips else ""
    ignore_auto = "yes" if ips else "no"
    res = run_live_cmd(
        ["nmcli", "connection", "modify", "uuid", norm_uuid, "ipv4.dns", dns_arg, "ipv4.ignore-auto-dns", ignore_auto],
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli connection modify failed (rc={res.rc})", before=before_fields)

    after_fields = _read_connection_fields(norm_uuid, ["connection.uuid", "ipv4.dns", "ipv4.ignore-auto-dns"], runner=runner, timeout=timeout)
    if after_fields is None:
        return _fail(f"Connection {norm_uuid} vanished during readback.", before=before_fields)

    actual_dns = [p.strip() for p in after_fields.get("ipv4.dns", "").split(",") if p.strip()]
    if actual_dns != ips:
        return _fail(
            f"DNS readback mismatch: expected {ips!r}, got {actual_dns!r}.",
            before=before_fields,
            after=after_fields,
        )
    return {"ok": True, "before": before_fields, "after": after_fields, "error": None}


def _build_ip_modify_args(
    prefix: str,
    cfg: dict[str, Any],
    *,
    version: int,
    valid_methods: frozenset[str],
) -> tuple[list[str], str]:
    method = str(cfg.get("method") or "auto").strip().lower()
    if method not in valid_methods:
        raise ValueError(f"Unsupported IPv{version} method: {method!r}.")

    args: list[str] = []
    if method == "manual":
        addrs = validate_cidr_list(cfg.get("addresses"), version=version)
        if not addrs:
            ex = "192.168.1.50/24" if version == 4 else "fd00::10/64"
            raise ValueError(f"Manual IPv{version} requires at least one address with prefix (e.g. {ex}).")
        gw = validate_gateway(cfg.get("gateway"), version=version)
        dns = validate_dns_list(cfg.get("dns"), version=version)
        search = validate_dns_search_list(cfg.get("dns_search"))
        ignore_auto = bool(cfg.get("ignore_auto_dns", bool(dns)))
        args.extend([
            f"{prefix}.method", "manual",
            f"{prefix}.addresses", ",".join(addrs),
            f"{prefix}.gateway", gw,
            f"{prefix}.dns", ",".join(dns),
            f"{prefix}.dns-search", ",".join(search),
            f"{prefix}.ignore-auto-dns", "yes" if ignore_auto else "no",
        ])
    elif method in ("disabled", "ignore", "link-local"):
        # Clear gateway/addresses before switching method away from manual
        args.extend([
            f"{prefix}.gateway", "",
            f"{prefix}.addresses", "",
            f"{prefix}.dns", "",
            f"{prefix}.dns-search", "",
            f"{prefix}.ignore-auto-dns", "no",
            f"{prefix}.method", method,
        ])
    else:
        dns = validate_dns_list(cfg.get("dns"), version=version)
        search = validate_dns_search_list(cfg.get("dns_search"))
        ignore_auto = bool(cfg.get("ignore_auto_dns", bool(dns)))
        args.extend([
            f"{prefix}.gateway", "",
            f"{prefix}.addresses", "",
            f"{prefix}.method", method,
            f"{prefix}.dns", ",".join(dns),
            f"{prefix}.dns-search", ",".join(search),
            f"{prefix}.ignore-auto-dns", "yes" if ignore_auto else "no",
        ])
    return args, method


def update_connection_profile(
    uuid: str,
    settings: dict[str, Any],
    *,
    apply_now: bool = True,
    runner: LiveRunner | None = None,
    timeout: float = 10.0,
) -> dict[str, Any]:
    """Validate and apply General, IPv4, IPv6, DNS, and MTU edits to a saved connection."""
    if not isinstance(settings, dict):
        return _fail("Settings payload must be a JSON object.")

    try:
        norm_uuid = validate_uuid(uuid)
    except ValueError as exc:
        return _fail(str(exc))

    before_res = get_connection_profile(norm_uuid, runner=runner, timeout=timeout)
    if not before_res.get("ok") or not before_res.get("profile"):
        return _fail(before_res.get("error") or f"Unknown connection UUID: {norm_uuid}")
    before_prof = before_res["profile"]

    mod_args: list[str] = []
    expected_autoconnect: bool | None = None
    expected_metered: str | None = None
    expected_ip4_method: str | None = None
    expected_ip6_method: str | None = None

    try:
        if "name" in settings and settings["name"] is not None:
            new_name = str(settings["name"]).strip()
            if not new_name:
                raise ValueError("Connection name cannot be empty.")
            mod_args.extend(["connection.id", new_name])

        if "autoconnect" in settings and settings["autoconnect"] is not None:
            expected_autoconnect = bool(settings["autoconnect"])
            mod_args.extend(["connection.autoconnect", "yes" if expected_autoconnect else "no"])

        if "metered" in settings and settings["metered"] is not None:
            mval = str(settings["metered"]).strip().lower()
            if mval not in VALID_METERED_VALUES:
                raise ValueError(f"Metered value must be yes, no, or unknown, got {settings['metered']!r}.")
            expected_metered = mval
            mod_args.extend(["connection.metered", mval])

        if "mtu" in settings:
            mtu_val = validate_mtu(settings["mtu"])
            ctype = before_prof.get("type", "")
            if ctype == "802-3-ethernet":
                mod_args.extend(["802-3-ethernet.mtu", "auto" if mtu_val == "auto" else mtu_val])
            elif ctype == "802-11-wireless":
                mod_args.extend(["802-11-wireless.mtu", "auto" if mtu_val == "auto" else mtu_val])

        if "ipv4" in settings and isinstance(settings["ipv4"], dict):
            ip4_args, expected_ip4_method = _build_ip_modify_args(
                "ipv4", settings["ipv4"], version=4, valid_methods=VALID_IPV4_METHODS
            )
            mod_args.extend(ip4_args)

        if "ipv6" in settings and isinstance(settings["ipv6"], dict):
            ip6_args, expected_ip6_method = _build_ip_modify_args(
                "ipv6", settings["ipv6"], version=6, valid_methods=VALID_IPV6_METHODS
            )
            mod_args.extend(ip6_args)
    except ValueError as exc:
        return _fail(str(exc), before=before_prof)

    if not mod_args:
        return _fail("No connection settings fields provided.", before=before_prof)

    res = run_live_cmd(
        ["nmcli", "connection", "modify", "uuid", norm_uuid] + mod_args,
        timeout=timeout,
        runner=runner,
        env=nmcli_env(),
    )
    if not res.ok:
        return _fail(res.err.strip() or f"nmcli connection modify failed (rc={res.rc})", before=before_prof)

    after_res = get_connection_profile(norm_uuid, runner=runner, timeout=timeout)
    if not after_res.get("ok") or not after_res.get("profile"):
        return _fail(after_res.get("error") or f"Connection {norm_uuid} vanished during readback.", before=before_prof)
    after_prof = after_res["profile"]

    if expected_autoconnect is not None and after_prof.get("autoconnect") is not expected_autoconnect:
        return _fail("Autoconnect readback mismatch.", before=before_prof, after=after_prof)
    if expected_metered is not None and after_prof.get("metered") != expected_metered:
        return _fail("Metered readback mismatch.", before=before_prof, after=after_prof)
    if expected_ip4_method is not None and after_prof.get("ipv4", {}).get("method") != expected_ip4_method:
        return _fail(
            f"IPv4 method readback mismatch: expected {expected_ip4_method!r}, got {after_prof.get('ipv4', {}).get('method')!r}.",
            before=before_prof,
            after=after_prof,
        )
    if expected_ip6_method is not None and after_prof.get("ipv6", {}).get("method") != expected_ip6_method:
        return _fail(
            f"IPv6 method readback mismatch: expected {expected_ip6_method!r}, got {after_prof.get('ipv6', {}).get('method')!r}.",
            before=before_prof,
            after=after_prof,
        )

    reapplied = False
    if apply_now:
        st = get_network_state(runner=runner, timeout=timeout)
        active_conn = _find_connection(st, norm_uuid) if st.get("available") else None
        if active_conn and active_conn.get("active"):
            up_res = run_live_cmd(
                ["nmcli", "connection", "up", "uuid", norm_uuid],
                timeout=max(5.0, float(timeout)),
                runner=runner,
                env=nmcli_env(),
            )
            if not up_res.ok:
                return _fail(
                    f"Settings saved, but failed to re-apply live connection: {up_res.err.strip() or f'rc={up_res.rc}'}",
                    before=before_prof,
                    after=after_prof,
                )
            reapplied = True

    return {"ok": True, "before": before_prof, "after": after_prof, "reapplied": reapplied, "error": None}
