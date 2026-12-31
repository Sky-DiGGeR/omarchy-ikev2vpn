#!/usr/bin/env python3
import ipaddress
import json
import re
import subprocess
import sys

import gi

gi.require_version("NM", "1.0")
from gi.repository import NM

STRONGSWAN_SERVICE = "org.freedesktop.NetworkManager.strongswan"
MAX_SUBNETS = 32
MAX_INPUT_LEN = 512
HOSTNAME_RE = re.compile(r"^(?=.{1,253}$)[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$")


def sanitize_text(value):
    text = str(value or "")
    text = text.replace("<", "‹").replace(">", "›")
    return text[:300]


def parse_subnets(raw):
    if len(raw) > MAX_INPUT_LEN:
        raise ValueError("Слишком длинный список сетей")
    parts = []
    for chunk in raw.replace(";", ",").replace("\n", ",").split(","):
        for item in chunk.split():
            if item:
                parts.append(item)
    if len(parts) > MAX_SUBNETS:
        raise ValueError("Слишком много подсетей (максимум %d)" % MAX_SUBNETS)
    nets = []
    for part in parts:
        net = ipaddress.ip_network(part, strict=False)
        nets.append(str(net))
    return nets


def validate_user(value):
    user = str(value or "").strip()
    if not user or len(user) > 128 or "," in user or "=" in user or "\n" in user:
        raise ValueError("Логин пустой или содержит недопустимые символы (, или =)")
    return user


def validate_server(value):
    server = str(value or "").strip()
    if not server or len(server) > 253:
        raise ValueError("Укажи адрес сервера")
    try:
        ipaddress.ip_address(server)
        return server
    except ValueError:
        pass
    if not HOSTNAME_RE.match(server):
        raise ValueError("Некорректный адрес сервера (нужен IP или доменное имя)")
    return server


def validate_profile_name(value, client=None):
    name = str(value or "").strip()
    if not name or len(name) > 64 or "\n" in name or "\r" in name or "," in name or "=" in name:
        raise ValueError("Некорректное имя профиля (1–64 символа, без , и =)")
    if client is not None:
        for conn in client.get_connections():
            if conn.get_id() == name:
                raise ValueError("Профиль с именем «%s» уже существует" % name)
    return name


def find_strongswan_profile(client, uuid):
    for conn in client.get_connections():
        if conn.get_uuid() != uuid or conn.get_connection_type() != "vpn":
            continue
        sv = conn.get_setting_vpn()
        if sv and sv.props.service_type == STRONGSWAN_SERVICE:
            return conn
    return None


def list_profiles():
    client = NM.Client.new(None)
    active_by_uuid = {}
    for ac in client.get_active_connections():
        cfg = ac.get_ip4_config()
        ips = [str(a.get_address()) for a in cfg.get_addresses()] if cfg else []
        active_by_uuid[ac.get_uuid()] = (int(ac.get_state()), ips[0] if ips else "")

    profiles = []
    for conn in client.get_connections():
        if conn.get_connection_type() != "vpn":
            continue
        sv = conn.get_setting_vpn()
        if not sv or sv.props.service_type != STRONGSWAN_SERVICE:
            continue
        uuid = conn.get_uuid()
        state, ip = active_by_uuid.get(uuid, (0, ""))
        status = "disconnected"
        if state == 2:
            status = "connected"
        elif state in (1, 3, 4):
            status = "connecting"

        data = dict(sv.props.data)
        raw_secrets = subprocess.run(
            ["nmcli", "-s", "-g", "vpn.secrets", "connection", "show", uuid],
            capture_output=True, text=True, timeout=10,
        ).stdout
        has_password = False
        for line in raw_secrets.splitlines():
            if line.strip().startswith("password") and "=" in line:
                has_password = bool(line.split("=", 1)[1].strip())

        profiles.append({
            "uuid": uuid,
            "name": sanitize_text(conn.get_id()),
            "state": status,
            "ip": sanitize_text(ip),
            "user": sanitize_text(data.get("user", "")),
            "server": sanitize_text(data.get("address", "")),
            "subnets": sanitize_text(data.get("remote-ts", "")),
            "hasPassword": has_password,
        })

    profiles.sort(key=lambda p: (0 if p["state"] == "connected" else 1 if p["state"] == "connecting" else 2, p["name"]))
    return {
        "ok": True,
        "profiles": profiles,
        "anyConnected": any(p["state"] == "connected" for p in profiles),
        "anyConnecting": any(p["state"] == "connecting" for p in profiles),
    }


def run_nmcli(args, timeout):
    proc = subprocess.run(["nmcli", *args], capture_output=True, text=True, timeout=timeout)
    if proc.returncode != 0:
        lines = [ln.strip() for ln in (proc.stdout + "\n" + proc.stderr).splitlines() if ln.strip()]
        msg = lines[-1] if lines else "nmcli failed"
        return {"ok": False, "error": sanitize_text(msg)}
    return {"ok": True}


def set_password(uuid, password):
    if not password or len(password) > 512:
        return {"ok": False, "error": "Пароль пустой или слишком длинный"}
    return run_nmcli(["connection", "modify", "uuid", uuid, "vpn.secrets", "password=" + password], timeout=20)


def down_other_active_profiles(keep_uuid):
    client = NM.Client.new(None)
    active_uuids = set(ac.get_uuid() for ac in client.get_active_connections())
    for conn in client.get_connections():
        u = conn.get_uuid()
        if u != keep_uuid and u in active_uuids and conn.get_connection_type() == "vpn":
            sv = conn.get_setting_vpn()
            if sv and sv.props.service_type == STRONGSWAN_SERVICE:
                run_nmcli(["--wait", "20", "connection", "down", "uuid", u], timeout=30)


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "list"
    try:
        if cmd == "list":
            result = list_profiles()
        elif cmd == "up" and len(sys.argv) == 3:
            down_other_active_profiles(sys.argv[2])
            result = run_nmcli(["--wait", "45", "connection", "up", "uuid", sys.argv[2]], timeout=55)
        elif cmd == "down" and len(sys.argv) == 3:
            result = run_nmcli(["--wait", "20", "connection", "down", "uuid", sys.argv[2]], timeout=30)
        elif cmd == "update-profile" and len(sys.argv) == 6:
            uuid, raw_user, raw_subnets, password = sys.argv[2:6]
            client = NM.Client.new(None)
            conn = find_strongswan_profile(client, uuid)
            if not conn:
                result = {"ok": False, "error": "IKEv2 profile not found"}
            else:
                user = validate_user(raw_user)
                nets = parse_subnets(raw_subnets)
                if not nets:
                    result = {"ok": False, "error": "Укажи хотя бы одну подсеть (например 192.168.0.0/24)"}
                else:
                    data = dict(conn.get_setting_vpn().props.data)
                    data["user"] = user
                    data["remote-ts"] = ";".join(nets)
                    if any("," in str(v) or "=" in str(v) for v in data.values()):
                        result = {"ok": False, "error": "Некорректный символ в параметрах профиля"}
                    else:
                        packed = ",".join(f"{k}={v}" for k, v in sorted(data.items()))
                        result = run_nmcli(["connection", "modify", "uuid", uuid, "vpn.data", packed], timeout=20)
                        if result.get("ok") and password:
                            result = set_password(uuid, password)
        elif cmd == "add-profile" and len(sys.argv) == 7:
            name, server, raw_user, raw_subnets, password = sys.argv[2:7]
            client = NM.Client.new(None)
            name = validate_profile_name(name, client)
            server = validate_server(server)
            user = validate_user(raw_user)
            nets = parse_subnets(raw_subnets)
            if not nets:
                result = {"ok": False, "error": "Укажи подсети для туннеля (например 192.168.0.0/24)"}
            else:
                packed = ",".join([
                    "address=" + server,
                    "method=eap",
                    "remote-ts=" + ";".join(nets),
                    "user=" + user,
                    "virtual=yes",
                    "encap=yes",
                ])
                args = [
                    "connection", "add", "type", "vpn", "con-name", name, "ifname", "*",
                    "vpn.service-type", STRONGSWAN_SERVICE, "vpn.data", packed,
                    "ipv4.never-default", "yes",
                ]
                result = run_nmcli(args, timeout=20)
                if result.get("ok") and password:
                    fresh = NM.Client.new(None)
                    new_conn = next((c for c in fresh.get_connections() if c.get_id() == name and c.get_connection_type() == "vpn"), None)
                    if new_conn:
                        new_uuid = new_conn.get_uuid()
                        pw_res = set_password(new_uuid, password)
                        result = pw_res
                        result["uuid"] = new_uuid
                if result.get("ok"):
                    fresh = NM.Client.new(None)
                    new_conn = next((c for c in fresh.get_connections() if c.get_id() == name and c.get_connection_type() == "vpn"), None)
                    if new_conn:
                        result["uuid"] = new_conn.get_uuid()
        elif cmd == "set-password" and len(sys.argv) == 3:
            result = set_password(sys.argv[1], sys.argv[2])
        else:
            result = {"ok": False, "error": "Unknown command"}
    except ValueError as exc:
        result = {"ok": False, "error": sanitize_text(str(exc))}
    except Exception as exc:
        result = {"ok": False, "error": sanitize_text(str(exc))}

    sys.stdout.write(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
