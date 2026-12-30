#!/usr/bin/env python3
"""Offline cross-language vector verification and iOS 16 static checks."""
from __future__ import annotations

import plistlib
import re
import struct
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]


def compact_hex(text: str) -> str:
    return re.sub(r"\s+", "", text).upper()


def hx(text: str) -> bytes:
    clean = compact_hex(text)
    return bytes.fromhex(clean)


def read_int(data: bytes, offset: int, fmt: str) -> int:
    size = struct.calcsize(fmt)
    assert offset >= 0 and offset + size <= len(data), "field out of bounds"
    return struct.unpack_from(fmt, data, offset)[0]


def decode_pvvx(data: bytes) -> dict:
    if len(data) < 15:
        raise ValueError("PVVX requires >= 15 bytes")
    mac = ":".join(f"{b:02X}" for b in reversed(data[:6]))
    return {
        "deviceKey": mac,
        "mac": mac,
        "temp": read_int(data, 6, "<h") * 0.01,
        "humi": read_int(data, 8, "<H") * 0.01,
        "mv": read_int(data, 10, "<H"),
        "battery": data[12],
        "counter": data[13],
        "flags": data[14],
    }


def decode_atc(data: bytes) -> dict:
    if len(data) != 13:
        raise ValueError("ATC1441 requires exactly 13 bytes")
    mac = ":".join(f"{b:02X}" for b in data[:6])
    return {
        "deviceKey": mac,
        "mac": mac,
        "temp": read_int(data, 6, ">h") * 0.1,
        "humi": data[8],
        "battery": data[9],
        "mv": read_int(data, 10, ">H"),
        "counter": data[12],
    }


BTHOME_LENGTHS = {
    0x00: 1, 0x01: 1, 0x02: 2, 0x03: 2, 0x04: 3, 0x05: 4,
    0x06: 2, 0x07: 2, 0x08: 1, 0x09: 4, 0x0A: 4, 0x0B: 2,
    0x0C: 2, 0x0D: 1, 0x0E: 1, 0x0F: 4, 0x10: 4, 0x12: 4,
    0x13: 4, 0x14: 4, 0x15: 4, 0x16: 2, 0x17: 2, 0x18: 2,
    0x19: 2, 0x1A: 1, 0x1F: 1, 0x20: 4, 0x21: 2, 0x2D: 4,
    0x2E: 1, 0x2F: 1, 0x30: 1, 0x3A: 1, 0x3F: 1, 0x40: 1,
    0x41: 1, 0x42: 1, 0x43: 1, 0x44: 2, 0x45: 2, 0x46: 2,
    0x4C: 4, 0x4D: 2, 0x4E: 2, 0x50: 4, 0x51: 2, 0x53: 1,
    0x54: 1, 0x58: 1, 0x59: 2, 0x5A: 2,
}


def decode_bthome(data: bytes, fallback_id: str, local_name: str = "BTHome") -> dict:
    if not data:
        raise ValueError("empty BTHome payload")
    info = data[0]
    if info & 0xE0 != 0x40:
        raise ValueError("unsupported BTHome version")
    base = {
        "deviceKey": fallback_id, "mac": "", "name": local_name,
        "temp": 0.0, "humi": 0.0, "battery": 0, "mv": 0,
        "counter": 0, "flags": info, "encrypted": bool(info & 1),
    }
    if info & 1:
        return base
    index = 1
    while index < len(data):
        oid = data[index]
        length = BTHOME_LENGTHS.get(oid)
        if length is None or index + 1 + length > len(data):
            break
        start = index + 1
        if oid == 0x00:
            base["counter"] = data[start]
        elif oid == 0x01:
            base["battery"] = data[start]
        elif oid == 0x02:
            base["temp"] = read_int(data, start, "<h") * 0.01
        elif oid == 0x03:
            base["humi"] = read_int(data, start, "<H") * 0.01
        elif oid == 0x0C:
            base["mv"] = read_int(data, start, "<H")
        elif oid == 0x2E:
            base["humi"] = float(data[start])
        elif oid == 0x45:
            base["temp"] = read_int(data, start, "<h") * 0.1
        index += 1 + length
    return base


def make_time_sync(epoch: int, tz_seconds: int) -> bytes:
    t = (epoch + tz_seconds) & 0xFFFFFFFF
    return b"\x23" + struct.pack("<I", t)


def make_fetch(count: int = 0xFFFF) -> bytes:
    return bytes([0x35]) + struct.pack("<H", count)


def parse_history(data: bytes, tz_seconds: int):
    if len(data) < 13 or data[0] != 0x35:
        return None
    cnt = read_int(data, 1, "<H")
    ts = read_int(data, 3, "<I")
    if cnt == 0 and ts == 0:
        return None
    return {
        "count": cnt,
        "ts": ts,
        "epoch": ts - tz_seconds,
        "temp": read_int(data, 7, "<h") / 100.0,
        "humi": read_int(data, 9, "<H") / 100.0,
        "vbat": read_int(data, 11, "<H"),
    }


def update_offsets(base: bytes, temp_steps: int, humi_steps: int) -> bytes:
    if len(base) < 9 or base[0] != 0x55:
        raise ValueError("invalid 0x55 config")
    out = bytearray(base)
    out[4] = temp_steps & 0xFF
    out[5] = humi_steps & 0xFF
    return bytes(out)


def close(a: float, b: float, eps: float = 1e-6) -> None:
    assert abs(a - b) <= eps, f"{a} != {b}"


def verify_vectors() -> None:
    pvvx_hex = "FFEEDDCCBBAA2909F415A40B550701"
    p = decode_pvvx(hx(pvvx_hex))
    assert p["mac"] == "AA:BB:CC:DD:EE:FF" and p["deviceKey"] == p["mac"]
    close(p["temp"], 23.45)
    close(p["humi"], 56.2)
    assert (p["battery"], p["mv"], p["counter"], p["flags"]) == (85, 2980, 7, 1)

    atc_hex = "A4C138AACC7800EA385C0BC409"
    a = decode_atc(hx(atc_hex))
    assert a["mac"] == "A4:C1:38:AA:CC:78"
    close(a["temp"], 23.4)
    assert (a["humi"], a["battery"], a["mv"], a["counter"]) == (56, 92, 3012, 9)
    assert decode_atc(hx("A4C138AACC78FF85385C0BC409"))["temp"] < 0

    bth_hex = "400007015502290903F4150CB80B"
    b = decode_bthome(hx(bth_hex), "CB-UUID-1234")
    assert b["deviceKey"] == "CB-UUID-1234" and b["mac"] == ""
    close(b["temp"], 23.45)
    close(b["humi"], 56.2)
    assert (b["battery"], b["mv"], b["counter"]) == (85, 3000, 7)

    alt = decode_bthome(hx("404585FF2E2A"), "F1")
    close(alt["temp"], -12.3)
    close(alt["humi"], 42)
    unknown = decode_bthome(hx("400007EE0102"), "F1")
    assert unknown["counter"] == 7
    truncated = decode_bthome(hx("40010729"), "F1")
    assert truncated["battery"] == 7 and truncated["temp"] == 0
    enc = decode_bthome(hx("41DEADBEEF"), "CB-ENC")
    assert enc["encrypted"] and enc["temp"] == 0 and enc["flags"] == 0x41
    for invalid in (hx("00070155"), hx("20070155")):
        try:
            decode_bthome(invalid, "X")
            raise AssertionError("non-v2 header accepted")
        except ValueError:
            pass
    for length in (0, 14):
        try:
            decode_pvvx(hx(pvvx_hex)[:length])
            raise AssertionError("short PVVX accepted")
        except ValueError:
            pass

    assert make_time_sync(1700000000, 8 * 3600).hex().upper() == "2380615465"
    assert make_time_sync(1700000000, 0).hex().upper() == "2300F15365"
    assert make_fetch().hex().upper() == "35FFFF"
    assert make_fetch(42).hex().upper() == "352A00"
    history_hex = "352A00806154652EFB2E16900B"
    rec = parse_history(hx(history_hex), 8 * 3600)
    assert rec is not None
    assert rec["count"] == 42 and rec["epoch"] == 1700000000 and rec["ts"] == 1700028800
    close(rec["temp"], -12.34)
    close(rec["humi"], 56.78)
    assert rec["vbat"] == 2960
    assert parse_history(b"\x35" + b"\x00" * 12, 8 * 3600) is None

    cfg_hex = "55010203F9F6040506AA"
    cfg = hx(cfg_hex)
    assert struct.unpack_from("<b", cfg, 4)[0] == -7
    assert struct.unpack_from("<b", cfg, 5)[0] == -10
    new_cfg = update_offsets(cfg, 5, -3)
    assert new_cfg.hex().upper() == "5501020305FD040506AA"
    assert new_cfg[:4] == cfg[:4] and new_cfg[6:] == cfg[6:]

    custom_layout = hx("80FF018501")
    assert read_int(custom_layout, 1, "<H") == 0x01FF == 511
    assert read_int(custom_layout, 2, ">H") == 0x0185

    print("[OK] Cross-language vectors: PVVX / ATC1441 / BTHome v2 / PVVX GATT 0x23,0x35,0x55")


def verify_swift_vectors_and_apis() -> None:
    tests_text = "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / "Tests").glob("*.swift"))
    tests_compact = compact_hex(tests_text)
    expected_vectors = [
        "FFEEDDCCBBAA2909F415A40B550701",
        "A4C138AACC7800EA385C0BC409",
        "400007015502290903F4150CB80B",
        "2380615465",
        "352A00806154652EFB2E16900B",
        "55010203F9F6040506AA",
        "5501020305FD040506AA",
    ]
    for vector in expected_vectors:
        assert vector in tests_compact, f"Swift tests missing cross-checked vector {vector}"

    forbidden = ["@Observable", "WeatherKit", "ContentUnavailableView", "chartXSelection"]
    two_arg_onchange = re.compile(r"\.onChange\(of:[^\n]*?\)\s*\{\s*[A-Za-z_][A-Za-z0-9_]*\s*,\s*[A-Za-z_][A-Za-z0-9_]*\s+in")
    swift_files = list(ROOT.rglob("*.swift"))
    assert len(swift_files) >= 25, f"Too few Swift files: {len(swift_files)}"
    for path in swift_files:
        text = path.read_text(encoding="utf-8")
        rel = path.relative_to(ROOT)
        for token in forbidden:
            assert token not in text, f"Forbidden API {token} in {rel}"
        assert not two_arg_onchange.search(text), f"Two-parameter onChange in {rel}"
        for match in re.finditer(r"\.containerBackground\(", text):
            prefix = text[max(0, match.start() - 320):match.start()]
            assert "#available(iOS 17.0, *)" in prefix, f"Unguarded containerBackground in {rel}"

    print(f"[OK] Static Swift checks: {len(swift_files)} files, zero forbidden iOS 17+ APIs")


def verify_yaml_and_plists() -> None:
    with (ROOT / "project.yml").open(encoding="utf-8") as f:
        project = yaml.safe_load(f)
    with (ROOT / "project-nowidget.yml").open(encoding="utf-8") as f:
        nowidget = yaml.safe_load(f)
    with (ROOT / ".github/workflows/ios-unsigned-ipa.yml").open(encoding="utf-8") as f:
        workflow = yaml.safe_load(f)

    assert project["targets"]["SenseHome"]["platform"] == "iOS"
    assert str(project["targets"]["SenseHome"]["deploymentTarget"]) == "16.0"
    assert project["settings"]["base"]["IPHONEOS_DEPLOYMENT_TARGET"] == "16.0"
    assert not project.get("packages"), "Third-party Swift packages are forbidden"
    assert "SenseHomeWidget" in project["targets"]
    assert "com.sensehome.app" in yaml.dump(project)
    assert "com.sensehome.app.widget" in yaml.dump(project)
    assert "SenseHomeWidget" not in nowidget["targets"]
    assert not nowidget["targets"]["SenseHome"].get("dependencies")

    triggers = workflow.get("on", workflow.get(True, {}))
    assert "push" in triggers and "workflow_dispatch" in triggers
    assert triggers["workflow_dispatch"]["inputs"]["include_widget"]["type"] == "boolean"
    assert triggers["workflow_dispatch"]["inputs"]["include_widget"]["default"] is True
    job_yaml = yaml.dump(workflow, allow_unicode=True)
    for required in ("macos-15", "brew install xcodegen", "xcodegen generate", "xcodebuild test", "xcodebuild build",
                     "Release-iphoneos", "zip -r -9 SenseHome-unsigned.ipa", "retention-days: 30"):
        assert required in job_yaml, f"Workflow missing: {required}"

    with (ROOT / "App/Info.plist").open("rb") as f:
        app_plist = plistlib.load(f)
    for key in ("NSBluetoothAlwaysUsageDescription", "NSLocationWhenInUseUsageDescription", "NSLocalNetworkUsageDescription"):
        assert isinstance(app_plist.get(key), str) and app_plist[key].strip()
    ats = app_plist["NSAppTransportSecurity"]
    assert ats["NSAllowsArbitraryLoads"] is True and ats["NSAllowsLocalNetworking"] is True

    with (ROOT / "Widget/Info.plist").open("rb") as f:
        widget_plist = plistlib.load(f)
    assert widget_plist["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
    for ent_path in ("App/SenseHome.entitlements", "Widget/SenseHomeWidget.entitlements"):
        with (ROOT / ent_path).open("rb") as f:
            ent = plistlib.load(f)
        assert ent["com.apple.security.application-groups"] == ["group.com.sensehome.app"]

    required_dirs = ["App", "Core/BLE", "Core/Decoders", "Core/Storage", "Core/Weather", "Core/Webhook",
                     "Features/Home", "Features/Detail", "Features/Discovery", "Features/ProtocolStudio",
                     "Features/Settings", "Shared", "Widget", "Tests", "scripts"]
    for rel in required_dirs:
        assert (ROOT / rel).is_dir(), f"Missing required directory {rel}"

    print("[OK] YAML project/workflow schemas, Info.plist permissions/ATS, App Groups, required directories")


def main() -> int:
    try:
        verify_vectors()
        verify_swift_vectors_and_apis()
        verify_yaml_and_plists()
    except Exception as exc:
        print(f"[FAIL] {exc}", file=sys.stderr)
        return 1
    print("ALL LOCAL VERIFICATION CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
