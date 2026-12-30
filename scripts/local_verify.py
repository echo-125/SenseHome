#!/usr/bin/env python3
"""Offline cross-language protocol vectors, iOS 16 static rules, icon and CI checks."""
from __future__ import annotations

import json
import plistlib
import re
import struct
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]


def compact_hex(text: str) -> str:
    return re.sub(r"[\s:]+", "", text).upper()


def hx(text: str) -> bytes:
    return bytes.fromhex(compact_hex(text))


def read_int(data: bytes, offset: int, fmt: str) -> int:
    size = struct.calcsize(fmt)
    assert offset >= 0 and offset + size <= len(data), "field out of bounds"
    return struct.unpack_from(fmt, data, offset)[0]


def decode_pvvx(data: bytes) -> dict:
    if len(data) < 15:
        raise ValueError("PVVX requires >= 15 bytes")
    mac = ":".join(f"{b:02X}" for b in reversed(data[:6]))
    return {
        "deviceKey": mac, "mac": mac,
        "temp": read_int(data, 6, "<h") * 0.01,
        "humi": read_int(data, 8, "<H") * 0.01,
        "mv": read_int(data, 10, "<H"), "battery": data[12],
        "counter": data[13], "flags": data[14],
    }


def decode_atc(data: bytes) -> dict:
    if len(data) != 13:
        raise ValueError("ATC1441 requires exactly 13 bytes")
    mac = ":".join(f"{b:02X}" for b in data[:6])
    return {
        "deviceKey": mac, "mac": mac,
        "temp": read_int(data, 6, ">h") * 0.1,
        "humi": data[8], "battery": data[9],
        "mv": read_int(data, 10, ">H"), "counter": data[12],
    }


BTHOME_LENGTHS = {
    0x00: 1, 0x01: 1, 0x02: 2, 0x03: 2, 0x04: 3, 0x05: 3,
    0x06: 2, 0x07: 2, 0x08: 1, 0x09: 4, 0x0A: 4, 0x0B: 2,
    0x0C: 2, 0x0D: 2, 0x0E: 1, 0x0F: 4, 0x10: 4, 0x12: 2,
    0x13: 2, 0x14: 4, 0x15: 4, 0x16: 2, 0x17: 2, 0x18: 2,
    0x19: 2, 0x1A: 1, 0x1F: 1, 0x20: 4, 0x21: 1, 0x2D: 1,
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
    out = {
        "deviceKey": fallback_id, "mac": "", "name": local_name,
        "temp": None, "humi": None, "battery": None, "mv": None,
        "pressure": None, "lux": None, "co2": None, "tvoc": None,
        "pm25": None, "motion": None, "window": None,
        "counter": 0, "flags": info, "encrypted": bool(info & 1),
    }
    if info & 1:
        return out
    index = 1
    while index < len(data):
        oid = data[index]
        length = BTHOME_LENGTHS.get(oid)
        if length is None or index + 1 + length > len(data):
            break
        start = index + 1
        if oid == 0x00:
            out["counter"] = data[start]
        elif oid == 0x01:
            out["battery"] = data[start]
        elif oid == 0x02:
            out["temp"] = read_int(data, start, "<h") * 0.01
        elif oid == 0x03:
            out["humi"] = read_int(data, start, "<H") * 0.01
        elif oid == 0x04:
            out["pressure"] = int.from_bytes(data[start:start + 3], "little") * 0.01
        elif oid == 0x05:
            out["lux"] = int.from_bytes(data[start:start + 3], "little") * 0.01
        elif oid == 0x0C:
            out["mv"] = read_int(data, start, "<H")
        elif oid == 0x0D:
            out["pm25"] = read_int(data, start, "<H")
        elif oid == 0x12:
            out["co2"] = read_int(data, start, "<H")
        elif oid == 0x13:
            out["tvoc"] = read_int(data, start, "<H")
        elif oid == 0x21:
            out["motion"] = data[start] != 0
        elif oid == 0x2D:
            out["window"] = data[start] != 0
        elif oid == 0x2E:
            out["humi"] = float(data[start])
        elif oid == 0x45:
            out["temp"] = read_int(data, start, "<h") * 0.1
        index += 1 + length
    return out


def decode_mibeacon(data: bytes, fallback_id: str) -> dict:
    if len(data) < 2:
        raise ValueError("MiBeacon requires >= 2 bytes")
    fc = read_int(data, 0, "<H")
    encrypted = bool(fc & 0x0008)
    has_mac = bool(fc & 0x0010)
    has_cap = bool(fc & 0x0020)
    has_obj = bool(fc & 0x0040)
    out = {"deviceKey": fallback_id, "mac": "", "temp": None, "humi": None,
           "battery": None, "mv": None, "encrypted": encrypted, "flags": fc}
    if encrypted:
        return out
    offset = 2
    if len(data) < offset + 3:
        raise ValueError("MiBeacon missing product/counter")
    offset += 2
    out["counter"] = data[offset]
    offset += 1
    if has_mac:
        if len(data) < offset + 6:
            raise ValueError("MiBeacon missing MAC")
        out["mac"] = ":".join(f"{b:02X}" for b in reversed(data[offset:offset + 6]))
        out["deviceKey"] = out["mac"]
        offset += 6
    if has_cap:
        if len(data) < offset + 1:
            raise ValueError("MiBeacon missing capability")
        cap = data[offset]
        offset += 1
        if cap & 0x20:
            if len(data) < offset + 2:
                raise ValueError("MiBeacon missing capability extra")
            offset += 2
    if has_obj:
        while offset + 3 <= len(data):
            oid = read_int(data, offset, "<H")
            length = data[offset + 2]
            offset += 3
            if offset + length > len(data):
                break
            if oid == 0x1004 and length == 2:
                out["temp"] = read_int(data, offset, "<h") * 0.1
            elif oid == 0x1006 and length == 2:
                out["humi"] = read_int(data, offset, "<H") * 0.1
            elif oid == 0x100A and length == 1:
                out["battery"] = data[offset]
            elif oid == 0x100D and length == 4:
                out["temp"] = read_int(data, offset, "<h") * 0.1
                out["humi"] = read_int(data, offset + 2, "<H") * 0.1
            offset += length
    return out


def decode_qingping(data: bytes) -> dict:
    if len(data) < 8:
        raise ValueError("Qingping requires >= 8 bytes")
    mac = ":".join(f"{b:02X}" for b in reversed(data[2:8]))
    out = {"deviceKey": mac, "mac": mac, "temp": None, "humi": None,
           "battery": None, "pressure": None, "co2": None, "mv": None}
    offset = 8
    while offset + 2 <= len(data):
        typ = data[offset]
        length = data[offset + 1]
        offset += 2
        if offset + length > len(data):
            break
        if typ == 0x01 and length == 4:
            out["temp"] = read_int(data, offset, "<h") * 0.1
            out["humi"] = read_int(data, offset + 2, "<H") * 0.1
        elif typ == 0x02 and length == 1:
            out["battery"] = data[offset]
        elif typ == 0x07 and length == 2:
            out["pressure"] = read_int(data, offset, "<H") * 0.01 * 10.0
        elif typ == 0x13 and length == 2:
            out["co2"] = read_int(data, offset, "<H")
        offset += length
    return out


def decode_switchbot(data: bytes, fallback_id: str) -> dict:
    if len(data) < 6:
        raise ValueError("SwitchBot requires >= 6 bytes")
    typ = data[0] & 0x7F
    if typ not in (0x54, 0x69, 0x77):
        raise ValueError("unsupported SwitchBot type")
    fraction = (data[3] & 0x0F) * 0.1
    integer = data[4] & 0x7F
    sign = 1.0 if (data[4] & 0x80) else -1.0
    return {
        "deviceKey": fallback_id, "mac": "", "type": typ,
        "battery": data[2] & 0x7F, "temp": sign * (integer + fraction),
        "humi": float(data[5] & 0x7F), "mv": None,
    }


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
        "count": cnt, "ts": ts, "epoch": ts - tz_seconds,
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
    assert a is not None, f"expected {b}, got None"
    assert abs(a - b) <= eps, f"{a} != {b}"


SWIFT_TEST_VECTORS = {
    "pvvx": "FFEEDDCCBBAA2909F415A40B550701",
    "atc": "A4C138AACC7800EA385C0BC409",
    "bthome": "400007015502290903F4150CB80B",
    "bthome_split_a": "4000E7016402BF0603F31E",
    "bthome_split_b": "4000E80CC712",
    "bthome_extended": "4002290903F4150155000704CD8B01053930000D120012A40113230021012D000CB80B",
    "mibeacon": "70005B050166554433221120AABB041002EA0006100237020A1001580D100485FF2B02",
    "mibeacon_nomac": "40005B0502041002EA000A10014D",
    "mibeacon_enc": "080001020304",
    "qingping": "AABBFFEEDDCCBBAA0104EA003702020158070294271302E001",
    "switchbot_pos": "540064359737",
    "switchbot_neg": "540064351737",
    "switchbot_69": "69005012812D",
    "switchbot_77": "77005012812D",
    "timesync_gmt8": "2380615465",
    "timesync_utc": "2300F15365",
    "history": "352A00806154652EFB2E16900B",
    "offsets_base": "55010203F9F6040506AA",
    "offsets_updated": "5501020305FD040506AA",
}


def verify_vectors() -> None:
    p = decode_pvvx(hx(SWIFT_TEST_VECTORS["pvvx"]))
    assert p["mac"] == "AA:BB:CC:DD:EE:FF"
    close(p["temp"], 23.45)
    close(p["humi"], 56.2)
    assert (p["battery"], p["mv"], p["counter"], p["flags"]) == (85, 2980, 7, 1)

    a = decode_atc(hx(SWIFT_TEST_VECTORS["atc"]))
    assert a["mac"] == "A4:C1:38:AA:CC:78"
    close(a["temp"], 23.4)
    assert (a["humi"], a["battery"], a["mv"], a["counter"]) == (56, 92, 3012, 9)
    close(decode_atc(hx("A4C138AACC78FF85385C0BC409"))["temp"], -12.3)

    b = decode_bthome(hx(SWIFT_TEST_VECTORS["bthome"]), "CB-UUID-1234")
    close(b["temp"], 23.45)
    close(b["humi"], 56.2)
    assert (b["battery"], b["mv"], b["counter"]) == (85, 3000, 7)
    assert b["pressure"] is None and b["co2"] is None

    split_a = decode_bthome(hx(SWIFT_TEST_VECTORS["bthome_split_a"]), "CB-SPLIT")
    assert (split_a["battery"], split_a["counter"], split_a["mv"]) == (100, 231, None)
    close(split_a["temp"], 17.27)
    close(split_a["humi"], 79.23)
    split_b = decode_bthome(hx(SWIFT_TEST_VECTORS["bthome_split_b"]), "CB-SPLIT")
    assert split_b["mv"] == 4807 and split_b["temp"] is None and split_b["humi"] is None
    assert split_b["battery"] is None and split_b["counter"] == 232

    ext = decode_bthome(hx(SWIFT_TEST_VECTORS["bthome_extended"]), "CB-EXT")
    close(ext["temp"], 23.45)
    close(ext["humi"], 56.2)
    assert (ext["battery"], ext["mv"], ext["counter"]) == (85, 3000, 7)
    close(ext["pressure"], 1013.25, 1e-3)
    close(ext["lux"], 123.45, 1e-3)
    assert (ext["pm25"], ext["co2"], ext["tvoc"], ext["motion"], ext["window"]) == (18, 420, 35, True, False)

    alt = decode_bthome(hx("404585FF2E2A"), "F1")
    close(alt["temp"], -12.3)
    close(alt["humi"], 42)
    assert decode_bthome(hx("400007EE0102"), "F1")["counter"] == 7
    trunc = decode_bthome(hx("40010729"), "F1")
    assert trunc["battery"] == 7 and trunc["temp"] is None and trunc["humi"] is None
    enc = decode_bthome(hx("41DEADBEEF"), "CB-ENC")
    assert enc["encrypted"] and enc["temp"] is None and enc["flags"] == 0x41
    for invalid in ("00070155", "20070155"):
        try:
            decode_bthome(hx(invalid), "X")
            raise AssertionError("non-v2 header accepted")
        except ValueError:
            pass
    for length in (0, 14):
        try:
            decode_pvvx(hx(SWIFT_TEST_VECTORS["pvvx"])[:length])
            raise AssertionError("short PVVX accepted")
        except ValueError:
            pass

    mi = decode_mibeacon(hx(SWIFT_TEST_VECTORS["mibeacon"]), "CB-MI")
    assert mi["mac"] == "11:22:33:44:55:66" and mi["deviceKey"] == mi["mac"]
    assert mi["battery"] == 88 and mi["mv"] is None and mi["counter"] == 1
    close(mi["temp"], -12.3)
    close(mi["humi"], 55.5)
    mi_nomac = decode_mibeacon(hx(SWIFT_TEST_VECTORS["mibeacon_nomac"]), "CB-MI-NOMAC")
    assert mi_nomac["deviceKey"] == "CB-MI-NOMAC" and mi_nomac["temp"] is not None
    close(mi_nomac["temp"], 23.4)
    assert mi_nomac["battery"] == 77 and mi_nomac["humi"] is None
    mi_enc = decode_mibeacon(hx(SWIFT_TEST_VECTORS["mibeacon_enc"]), "CB-MI-ENC")
    assert mi_enc["encrypted"] and mi_enc["temp"] is None and mi_enc["humi"] is None

    qp = decode_qingping(hx(SWIFT_TEST_VECTORS["qingping"]))
    assert qp["mac"] == "AA:BB:CC:DD:EE:FF"
    close(qp["temp"], 23.4)
    close(qp["humi"], 56.7)
    assert (qp["battery"], qp["co2"]) == (88, 480)
    close(qp["pressure"], 1013.2, 1e-3)

    sw = decode_switchbot(hx(SWIFT_TEST_VECTORS["switchbot_pos"]), "CB-SW")
    assert sw["battery"] == 100 and sw["type"] == 0x54
    close(sw["temp"], 23.5)
    close(sw["humi"], 55)
    close(decode_switchbot(hx(SWIFT_TEST_VECTORS["switchbot_neg"]), "CB-SW")["temp"], -23.5)
    for key, typ in (("switchbot_69", 0x69), ("switchbot_77", 0x77)):
        assert decode_switchbot(hx(SWIFT_TEST_VECTORS[key]), "X")["type"] == typ
    try:
        decode_switchbot(hx("55005012812D"), "X")
        raise AssertionError("unsupported SwitchBot type accepted")
    except ValueError:
        pass

    assert make_time_sync(1700000000, 8 * 3600).hex().upper() == SWIFT_TEST_VECTORS["timesync_gmt8"]
    assert make_time_sync(1700000000, 0).hex().upper() == SWIFT_TEST_VECTORS["timesync_utc"]
    assert make_fetch().hex().upper() == "35FFFF"
    assert make_fetch(42).hex().upper() == "352A00"
    rec = parse_history(hx(SWIFT_TEST_VECTORS["history"]), 8 * 3600)
    assert rec is not None and rec["count"] == 42 and rec["epoch"] == 1700000000
    close(rec["temp"], -12.34)
    close(rec["humi"], 56.78)
    assert rec["vbat"] == 2960
    assert parse_history(b"\x35" + b"\x00" * 12, 8 * 3600) is None
    cfg = hx(SWIFT_TEST_VECTORS["offsets_base"])
    assert struct.unpack_from("<b", cfg, 4)[0] == -7
    assert struct.unpack_from("<b", cfg, 5)[0] == -10
    assert update_offsets(cfg, 5, -3).hex().upper() == SWIFT_TEST_VECTORS["offsets_updated"]

    tests_text = "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / "Tests").glob("*.swift"))
    tests_compact = compact_hex(tests_text)
    for name, vector in SWIFT_TEST_VECTORS.items():
        assert vector in tests_compact, f"Swift tests missing {name} vector {vector}"
    print("[OK] 6 protocol families Python/Swift cross-vectors: PVVX, ATC1441, BTHome v2 (+split/extended), MiBeacon, Qingping, SwitchBot; PVVX GATT 0x23/0x35/0x55")


def verify_icon_and_assets() -> None:
    icon_path = ROOT / "App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
    assert icon_path.is_file(), "Missing AppIcon-1024.png"
    raw = icon_path.read_bytes()
    assert raw[:8] == b"\x89PNG\r\n\x1a\n", "Invalid PNG signature"
    width, height, bit_depth, color_type = struct.unpack(">IIBB", raw[16:26])
    assert (width, height) == (1024, 1024), f"Unexpected icon size {width}x{height}"
    assert bit_depth == 8, f"Unexpected bit depth {bit_depth}"
    assert color_type == 2, f"App icon must be RGB without alpha (color type 2), got {color_type}"
    assert len(raw) > 10000, "Icon PNG unexpectedly small"

    with (ROOT / "App/Assets.xcassets/Contents.json").open(encoding="utf-8") as f:
        catalog = json.load(f)
    assert catalog["info"]["author"] == "xcode"
    with (ROOT / "App/Assets.xcassets/AppIcon.appiconset/Contents.json").open(encoding="utf-8") as f:
        contents = json.load(f)
    images = contents["images"]
    assert len(images) == 1
    entry = images[0]
    assert entry["idiom"] == "universal" and entry.get("platform") == "ios"
    assert entry["size"] == "1024x1024" and entry["filename"] == "AppIcon-1024.png"

    generator = (ROOT / "scripts/generate_icon.py").read_text(encoding="utf-8")
    for token in ("PIL", "zlib", "struct", "AppIcon-1024.png"):
        assert token in generator, f"generate_icon.py missing {token}"
    print("[OK] AppIcon-1024.png verified 1024x1024 RGB (no alpha), asset Contents.json and generator script")


def verify_swift_rules() -> None:
    forbidden = ["@Observable", "WeatherKit", "ContentUnavailableView", "chartXSelection"]
    two_arg_onchange = re.compile(r"\.onChange\(of:[^\n]*?\)\s*\{\s*[A-Za-z_][A-Za-z0-9_]*\s*,\s*[A-Za-z_][A-Za-z0-9_]*\s+in")
    swift_files = list(ROOT.rglob("*.swift"))
    assert len(swift_files) >= 40, f"Too few Swift files: {len(swift_files)}"
    for path in swift_files:
        text = path.read_text(encoding="utf-8")
        rel = path.relative_to(ROOT)
        for token in forbidden:
            assert token not in text, f"Forbidden API {token} in {rel}"
        assert not two_arg_onchange.search(text), f"Two-parameter onChange in {rel}"
        for match in re.finditer(r"\.containerBackground\(", text):
            prefix = text[max(0, match.start() - 360):match.start()]
            assert "#available(iOS 17.0, *)" in prefix, f"Unguarded containerBackground in {rel}"
        assert "温湿家" not in text, f"Old app name 温湿家 remains in {rel}"

    model = (ROOT / "Core/SensorModels.swift").read_text(encoding="utf-8")
    for field in ("temperatureC", "humidityPercent", "batteryPercent", "batteryMv", "pressureHpa",
                  "illuminanceLux", "co2Ppm", "tvocUgM3", "pm25UgM3", "motionDetected", "windowOpen"):
        assert re.search(rf"var {field}: [A-Za-z]+\?", model), f"SensorReading.{field} must be Optional"
    assert "func merging(_ incoming: SensorReading)" in model, "Missing field-level merge"
    detail = (ROOT / "Features/Detail/DeviceDetailView.swift").read_text(encoding="utf-8")
    assert "let yDomain: ClosedRange<Double>" in detail and ".chartYScale(domain: yDomain)" in detail
    assert "HStack(alignment: .firstTextBaseline, spacing: 2)" in detail
    assert "struct DeviceAlertConfig" in (ROOT / "Core/Alerts/AlertModels.swift").read_text(encoding="utf-8")
    assert "UNUserNotificationCenter" in (ROOT / "Core/Alerts/AlertManager.swift").read_text(encoding="utf-8")

    settings_view = (ROOT / "Features/Settings/SettingsView.swift").read_text(encoding="utf-8")
    for token in ("BLEManager", "DeviceStore", "@EnvironmentObject private var ble", "@EnvironmentObject private var store"):
        assert token not in settings_view, f"SettingsView must not subscribe high-frequency {token}"
    assert "SettingsStore" in settings_view

    device_store = (ROOT / "Core/Storage/DeviceStore.swift").read_text(encoding="utf-8")
    assert "com.sensehome.storage" in (ROOT / "Core/Storage/StorageQueue.swift").read_text(encoding="utf-8")
    assert "3.5" in device_store and "StorageQueue" in device_store, "Device cache debounce/async queue missing"
    assert "SnapshotStore.save" in device_store and "StorageQueue.async" in device_store
    assert "cleanedHistory" in device_store and "temperatureC == 0.0 && $0.humidityPercent == 0.0" in device_store

    ble = (ROOT / "Core/BLE/BLEManager.swift").read_text(encoding="utf-8")
    for token in ("bleQueue", "flushBatch", "beginDiscovery", "endDiscovery", "pendingReadings", "1.0"):
        assert token in ble, f"BLEManager missing {token}"
    gatt = (ROOT / "Core/BLE/PVVXGATTClient.swift").read_text(encoding="utf-8")
    for token in ("180A", "2A26", "2A27", "非 PVVX 固件", "lastHistorySyncDate"):
        assert token in gatt, f"PVVXGATTClient missing {token}"
    weather = (ROOT / "Core/Weather/WeatherService.swift").read_text(encoding="utf-8")
    for token in ("CLGeocoder", "subLocality", "handleAppBecameActive", "lastGPSCoordinate", "lastGPSName"):
        assert token in weather, f"WeatherService missing {token}"
    assert "struct WeatherSettings" in (ROOT / "Core/Weather/WeatherModels.swift").read_text(encoding="utf-8")

    test_names = ["BTHomeSplitPacketMergeTests", "ExtendedDecodersTests",
                  "PersistenceAndBackupTests", "AlertAndComfortTests"]
    tests_text = "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / "Tests").glob("*.swift"))
    for name in test_names:
        assert f"final class {name}" in tests_text, f"Missing test suite {name}"

    for path in list(ROOT.rglob("*.swift")) + list(ROOT.rglob("*.plist")):
        assert "温湿家" not in path.read_text(encoding="utf-8"), f"Old app name remains in {path.relative_to(ROOT)}"
    print(f"[OK] Static Swift rules: {len(swift_files)} files, Optional model, SettingsView isolation, async storage, BLE batching, 6 decoders, required test suites")


def verify_yaml_plists() -> None:
    with (ROOT / "project.yml").open(encoding="utf-8") as f:
        project = yaml.safe_load(f)
    with (ROOT / "project-nowidget.yml").open(encoding="utf-8") as f:
        nowidget = yaml.safe_load(f)
    with (ROOT / ".github/workflows/ios-unsigned-ipa.yml").open(encoding="utf-8") as f:
        workflow = yaml.safe_load(f)

    for doc, with_widget in ((project, True), (nowidget, False)):
        assert doc["settings"]["base"]["IPHONEOS_DEPLOYMENT_TARGET"] == "16.0"
        assert str(doc["targets"]["SenseHome"]["deploymentTarget"]) == "16.0"
        assert not doc.get("packages"), "Third-party Swift packages are forbidden"
        app_settings = doc["targets"]["SenseHome"]["settings"]["base"]
        assert app_settings["ASSETCATALOG_COMPILER_APPICON_NAME"] == "AppIcon"
        assert app_settings["PRODUCT_BUNDLE_IDENTIFIER"] == "com.sensehome.app"
        assert app_settings["MARKETING_VERSION"] == "1.1.0"
        sources = doc["targets"]["SenseHome"]["sources"]
        assert any(item["path"] == "App" for item in sources)
        assert ("SenseHomeWidget" in doc["targets"]) == with_widget
        if with_widget:
            assert doc["targets"]["SenseHomeWidget"]["settings"]["base"]["PRODUCT_BUNDLE_IDENTIFIER"] == "com.sensehome.app.widget"
            assert doc["targets"]["SenseHome"].get("dependencies")
        else:
            assert not doc["targets"]["SenseHome"].get("dependencies")
    assert nowidget["targets"]["SenseHomeTests"]["dependencies"][0]["target"] == "SenseHome"

    triggers = workflow.get("on", workflow.get(True, {}))
    assert "push" in triggers and "workflow_dispatch" in triggers
    dispatch = triggers["workflow_dispatch"]["inputs"]
    assert dispatch["include_widget"]["type"] == "boolean" and dispatch["include_widget"]["default"] is True
    assert dispatch["runner"]["type"] == "choice"
    assert dispatch["runner"]["options"] == ["macos-15", "macos-14"]
    assert dispatch["runner"]["default"] == "macos-15"
    assert dispatch["build_both_variants"]["type"] == "boolean" and dispatch["build_both_variants"]["default"] is True
    assert dispatch["skip_tests"]["type"] == "boolean" and dispatch["skip_tests"]["default"] is False
    assert workflow["concurrency"]["group"] == "ios-build-${{ github.ref }}"
    assert workflow["concurrency"]["cancel-in-progress"] is True
    assert workflow["jobs"]["build-and-test"]["runs-on"] == "${{ inputs.runner || 'macos-15' }}"
    job_yaml = yaml.dump(workflow, allow_unicode=True)
    for required in ("HOMEBREW_NO_AUTO_UPDATE", "HOMEBREW_NO_INSTALL_CLEANUP", "brew install xcodegen",
                     "xcodegen generate", "xcodebuild test", "xcodebuild build", "Release-iphoneos",
                     "zip -r -9", "SenseHome-unsigned.ipa", "SenseHome-nowidget-unsigned.ipa",
                     "Assets.car", "CFBundleIconName", "_CodeSignature", "SenseHome-unsigned-ipa",
                     "SenseHome-nowidget-unsigned-ipa", "retention-days: 30", "project-nowidget.yml",
                     "refs/tags/v", "skip_tests", "include_widget", "runner"):
        assert required in job_yaml, f"Workflow missing: {required}"

    with (ROOT / "App/Info.plist").open("rb") as f:
        app_plist = plistlib.load(f)
    assert app_plist["CFBundleDisplayName"] == "SenseHome"
    for key in ("NSBluetoothAlwaysUsageDescription", "NSLocationWhenInUseUsageDescription", "NSLocalNetworkUsageDescription"):
        assert isinstance(app_plist.get(key), str) and app_plist[key].strip()
    ats = app_plist["NSAppTransportSecurity"]
    assert ats["NSAllowsArbitraryLoads"] is True and ats["NSAllowsLocalNetworking"] is True
    with (ROOT / "Widget/Info.plist").open("rb") as f:
        widget_plist = plistlib.load(f)
    assert widget_plist["CFBundleDisplayName"] == "SenseHome"
    assert widget_plist["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
    for ent_path in ("App/SenseHome.entitlements", "Widget/SenseHomeWidget.entitlements"):
        with (ROOT / ent_path).open("rb") as f:
            ent = plistlib.load(f)
        assert ent["com.apple.security.application-groups"] == ["group.com.sensehome.app"]

    required_dirs = ["App", "Core/Alerts", "Core/BLE", "Core/Decoders", "Core/Storage", "Core/Weather",
                     "Core/Webhook", "Features/Home", "Features/Detail", "Features/Discovery",
                     "Features/ProtocolStudio", "Features/Settings", "Shared", "Widget", "Tests", "scripts"]
    for rel in required_dirs:
        assert (ROOT / rel).is_dir(), f"Missing required directory {rel}"
    assert (ROOT / "scripts/generate_icon.py").is_file()
    print("[OK] project.yml/project-nowidget.yml, dual-IPA workflow inputs/verifications, Info.plist/ATS/App Groups")


def main() -> int:
    try:
        verify_vectors()
        verify_icon_and_assets()
        verify_swift_rules()
        verify_yaml_plists()
    except Exception as exc:
        print(f"[FAIL] {exc}", file=sys.stderr)
        return 1
    print("ALL LOCAL VERIFICATION CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
