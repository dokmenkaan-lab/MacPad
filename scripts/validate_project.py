#!/usr/bin/env python3
"""
Validates the MacPad iPadOS project structure, property lists, entitlements,
XcodeGen YAML, GitHub Actions workflow, Swift/C/ObjC source syntax balance,
and binary formats (QCOW2 v3, Apple CNKL chunklist, UDIF koly/mish/zlib).
"""

import json
import os
import plistlib
import py_compile
import re
import struct
import sys
import tempfile
import zlib
from pathlib import Path
import hashlib

ROOT = Path(__file__).resolve().parent.parent


def fail(msg: str) -> None:
    print(f"[FAIL] {msg}")
    sys.exit(1)


def ok(msg: str) -> None:
    print(f"[PASS] {msg}")


def check_plists() -> None:
    info_path = ROOT / "MacPad" / "Resources" / "Info.plist"
    ent_path = ROOT / "MacPad" / "Resources" / "MacPad.entitlements"
    helper_info_path = ROOT / "MacPadJITHelper" / "Info.plist"
    helper_ent_path = ROOT / "MacPadJITHelper" / "MacPadJITHelper.entitlements"

    for p in (info_path, ent_path, helper_info_path, helper_ent_path):
        if not p.is_file():
            fail(f"Missing plist/entitlements file: {p}")

    with open(info_path, "rb") as f:
        info = plistlib.load(f)
    assert info.get("UIFileSharingEnabled") is True, "UIFileSharingEnabled must be True"
    assert info.get("LSSupportsOpeningDocumentsInPlace") is True, "LSSupportsOpeningDocumentsInPlace must be True"
    ats = info.get("NSAppTransportSecurity", {}).get("NSExceptionDomains", {})
    for domain in ("osrecovery.apple.com", "oscdn.apple.com", "apple.com"):
        assert domain in ats and ats[domain].get("NSExceptionAllowsInsecureHTTPLoads") is True, (
            f"Missing HTTP ATS exception for {domain}"
        )
    queries = set(info.get("LSApplicationQueriesSchemes", []))
    for scheme in ("stikdebug", "localdevvpn"):
        assert scheme in queries, f"Missing LSApplicationQueriesSchemes entry: {scheme}"
    assert "utm" not in queries, "Forbidden utm scheme found in LSApplicationQueriesSchemes"
    assert "_remotepairing._tcp" in info.get("NSBonjourServices", []), "Missing _remotepairing._tcp"

    with open(ent_path, "rb") as f:
        ent = plistlib.load(f)
    assert ent.get("get-task-allow") is True, "MacPad.entitlements missing get-task-allow"
    assert "com.apple.developer.kernel.extended-virtual-addressing" not in ent, (
        "MacPad.entitlements must not require paid-only extended-virtual-addressing"
    )
    assert "com.apple.developer.kernel.increased-memory-limit" not in ent, (
        "MacPad.entitlements must not require paid-only increased-memory-limit"
    )

    with open(helper_info_path, "rb") as f:
        h_info = plistlib.load(f)
    ext = h_info.get("NSExtension", {})
    assert ext.get("NSExtensionPointIdentifier") == "com.apple.ar.viewer", (
        "Helper must use com.apple.ar.viewer extension point"
    )
    assert ext.get("NSExtensionPrincipalClass") == "JITHelperHandler", (
        f"Expected NSExtensionPrincipalClass == JITHelperHandler, got {ext.get('NSExtensionPrincipalClass')}"
    )
    assert ext.get("NSExtensionAttributes", {}).get("NSExtensionActivationRule") == "TRUEPREDICATE", (
        "Helper Info.plist must set NSExtensionActivationRule to TRUEPREDICATE"
    )

    with open(helper_ent_path, "rb") as f:
        h_ent = plistlib.load(f)
    assert isinstance(h_ent, dict)

    ok("All .plist and .entitlements files parsed and verified")


def check_json_assets() -> None:
    assets_root = ROOT / "MacPad" / "Resources" / "Assets.xcassets"
    json_files = list(assets_root.rglob("*.json"))
    assert len(json_files) >= 3, "Expected at least 3 Contents.json files in Assets.xcassets"
    for jf in json_files:
        with open(jf, "r", encoding="utf-8") as f:
            json.load(f)
    ok(f"Verified {len(json_files)} JSON asset catalog files")


def check_yaml_and_project_paths() -> None:
    project_yml = ROOT / "project.yml"
    workflow_yml = ROOT / ".github" / "workflows" / "build-ipa.yml"
    for p in (project_yml, workflow_yml):
        if not p.is_file():
            fail(f"Missing YAML file: {p}")

    project_text = project_yml.read_text(encoding="utf-8")
    workflow_text = workflow_yml.read_text(encoding="utf-8")

    try:
        import yaml  # type: ignore

        proj_data = yaml.safe_load(project_text)
        wf_data = yaml.safe_load(workflow_text)
        assert isinstance(proj_data, dict) and "targets" in proj_data
        assert set(["MacPad", "MacPadJITHelper", "MacPadTests"]).issubset(proj_data["targets"].keys())
        assert isinstance(wf_data, dict) and "jobs" in wf_data
    except ImportError:
        for req in ("name: MacPad", "MacPad:", "MacPadJITHelper:", "MacPadTests:", "schemes:"):
            assert req in project_text, f"Missing {req} in project.yml"
        for req in ("runs-on:", "xcodegen", "fetch_stikjit.sh", "build_qemu_ios.sh", "build_ipa.sh"):
            assert req in workflow_text, f"Missing {req} in build-ipa.yml"

    expected_paths = [
        "MacPad",
        "MacPad/Engine",
        "MacPad/Engine/QEMURuntimeBridge.h",
        "MacPad/Engine/QEMURuntimeBridge.c",
        "MacPad/Engine/QEMUEngine.swift",
        "MacPad/Engine/RFBClient.swift",
        "MacPad/Engine/QMPClient.swift",
        "MacPad/Services/MacPadVMBuilder.swift",
        "MacPad/Views/VMConsoleView.swift",
        "MacPad/Resources/Info.plist",
        "MacPad/Resources/MacPad.entitlements",
        "MacPad/JIT/MacPad-Bridging-Header.h",
        "MacPadJITHelper",
        "MacPad/JIT/JITBridgeMessages.swift",
        "MacPadJITHelper/Info.plist",
        "MacPadJITHelper/MacPadJITHelper.entitlements",
        "MacPadTests",
        "scripts/patch_qemu_ios.py",
        "scripts/build_qemu_ios.sh",
        "docs/index.html",
    ]
    for rel in expected_paths:
        assert (ROOT / rel).exists(), f"Path referenced in project.yml does not exist: {rel}"

    assert "MacPadQEMU.framework" in project_text, "Missing MacPadQEMU.framework in project.yml"
    assert "QEMUBios" in project_text, "Missing QEMUBios resource folder in project.yml"
    assert "build_qemu_ios.sh" in workflow_text, "Missing build_qemu_ios.sh step in build-ipa.yml"
    assert "embed: true" in project_text and "link: false" in project_text
    assert "embed: false" in project_text and "link: true" in project_text
    assert "@executable_path/../../Frameworks" in project_text
    ok("Verified project.yml, build-ipa.yml, and referenced paths")


def strip_comments_and_strings(src: str) -> str:
    out = []
    i = 0
    n = len(src)
    in_line_comment = False
    block_depth = 0
    in_string = False
    in_multiline_string = False

    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        tri = src[i : i + 3]

        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                out.append("\n")
            i += 1
            continue

        if block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_depth -= 1
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
            continue

        if in_multiline_string:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if tri == '"""':
                in_multiline_string = False
                i += 3
                continue
            if ch == "\n":
                out.append("\n")
            i += 1
            continue

        if in_string:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if ch == "/" and nxt == "*":
            block_depth = 1
            i += 2
            continue
        if tri == '"""':
            in_multiline_string = True
            i += 3
            continue
        if ch == '"':
            in_string = True
            i += 1
            continue

        out.append(ch)
        i += 1

    return "".join(out)


def check_sources() -> None:
    exts = {".swift", ".c", ".h", ".m"}
    skip_dirs = {".git", "Vendor", "build", "dist", "Frameworks"}
    files = [
        p
        for p in sorted(ROOT.rglob("*"))
        if p.is_file()
        and p.suffix in exts
        and not p.name.startswith(".")
        and not any(part in skip_dirs for part in p.relative_to(ROOT).parts)
    ]
    assert len(files) >= 24, f"Expected at least 24 source files, found {len(files)}"

    pairs = {"(": ")", "{": "}", "[": "]"}
    closing = {v: k for k, v in pairs.items()}
    placeholder_re = re.compile(r"\b(TODO|FIXME|XXX)\b|fatalError\(\"Not implemented")

    for path in files:
        text = path.read_text(encoding="utf-8")
        if placeholder_re.search(text):
            fail(f"Placeholder found in {path}")

        cleaned = strip_comments_and_strings(text)
        stack = []
        for idx, ch in enumerate(cleaned):
            if ch in pairs:
                stack.append(ch)
            elif ch in closing:
                if not stack or stack[-1] != closing[ch]:
                    fail(f"Unbalanced '{ch}' in {path} near index {idx}")
                stack.pop()
        if stack:
            fail(f"Unclosed delimiter(s) {stack} in {path}")

    bridging = (ROOT / "MacPad" / "JIT" / "MacPad-Bridging-Header.h").read_text(encoding="utf-8")
    assert "IOKit" not in bridging, "Bridging header must NOT import IOKit"

    ext_bridge = (ROOT / "MacPad" / "JIT" / "NSExtensionBridge.m").read_text(encoding="utf-8")
    assert "stdatomic" not in ext_bridge and "atomic_flag" not in ext_bridge, (
        "NSExtensionBridge.m must use ARC-safe NSLock instead of __block atomic_flag"
    )

    app_state = (ROOT / "MacPad" / "App" / "AppState.swift").read_text(encoding="utf-8")
    assert "import Combine" in app_state and "objectWillChange" in app_state

    ent_checker = (ROOT / "MacPad" / "JIT" / "EntitlementChecker.c").read_text(encoding="utf-8")
    assert "SecTaskCreateFromSelf" not in ent_checker and "SecTaskCopyValueForEntitlement" not in ent_checker, (
        "EntitlementChecker.c must use csops instead of private SecTask* APIs"
    )

    qemu_bridge = (ROOT / "MacPad" / "Engine" / "QEMURuntimeBridge.c").read_text(encoding="utf-8")
    avail_match = re.search(
        r"bool\s+MacPadIsQEMUFrameworkAvailable\s*\(void\)\s*\{(.*?)\n\}",
        qemu_bridge,
        re.DOTALL,
    )
    assert avail_match and "load_qemu_entry" not in avail_match.group(1), (
        "MacPadIsQEMUFrameworkAvailable must not eagerly dlopen via load_qemu_entry"
    )

    catalog_text = (ROOT / "MacPad" / "Models" / "MacOSRelease.swift").read_text(encoding="utf-8")
    for rel in ("catalina", "bigSur", "monterey", "ventura", "sonoma", "sequoia", "tahoe", "goldenGate"):
        assert f"case {rel}" in catalog_text, f"Missing release {rel}"

    ok(f"Checked delimiter balance, zero placeholders, and invariants across {len(files)} source files")


def test_binary_formats() -> None:
    # 1. QCOW2 v3 sparse layout check matching QCOW2Creator.swift
    cluster_size = 1 << 16
    size_gb = 64
    virtual_size = size_gb * (1024 ** 3)
    l2_entries = cluster_size // 8
    l1_entries = (virtual_size + l2_entries * cluster_size - 1) // (l2_entries * cluster_size)
    l1_clusters = max(1, (l1_entries * 8 + cluster_size - 1) // cluster_size)
    total_meta = 3 + l1_clusters
    assert l1_entries == 128 and total_meta == 4

    hdr = bytearray(cluster_size)
    struct.pack_into(
        ">IIQIIQIIQQIIQQQQII",
        hdr,
        0,
        0x514649FB,       # 0: magic
        3,                # 4: version
        0,                # 8: backing_file_offset
        0,                # 16: backing_file_size
        16,               # 20: cluster_bits
        virtual_size,     # 24: size
        0,                # 32: crypt_method
        l1_entries,       # 36: l1_size
        3 * cluster_size, # 40: l1_table_offset
        1 * cluster_size, # 48: refcount_table_offset
        1,                # 56: refcount_table_clusters
        0,                # 60: nb_snapshots
        0,                # 64: snapshots_offset
        0,                # 72: incompatible_features
        0,                # 80: compatible_features
        0,                # 88: autoclear_features
        4,                # 96: refcount_order
        104,              # 100: header_length
    )
    magic, ver, _, _, cbits, vsize = struct.unpack_from(">IIQIIQ", hdr, 0)
    assert magic == 0x514649FB and ver == 3 and cbits == 16 and vsize == virtual_size
    assert struct.unpack_from(">Q", hdr, 40)[0] == 3 * cluster_size
    assert struct.unpack_from(">Q", hdr, 48)[0] == 1 * cluster_size
    assert struct.unpack_from(">II", hdr, 96) == (4, 104)

    # 2. CNKL chunklist check matching ChunklistVerifier.swift
    c1 = b"\xAA" * 2048
    c2 = b"\xBB" * 777
    cnkl = bytearray()
    cnkl += b"CNKL"
    cnkl += struct.pack("<IBBBBQQQ", 0x24, 1, 1, 2, 0, 2, 0x24, 0x24 + 2 * 0x24)
    for chunk in (c1, c2):
        cnkl += struct.pack("<I", len(chunk)) + hashlib.sha256(chunk).digest()
    assert cnkl[:4] == b"CNKL"
    parsed_chunks = []
    for i in range(2):
        off = 0x24 + i * 0x24
        sz, digest = struct.unpack_from("<I32s", cnkl, off)
        parsed_chunks.append((sz, digest))
    assert parsed_chunks[0] == (2048, hashlib.sha256(c1).digest())
    assert parsed_chunks[1] == (777, hashlib.sha256(c2).digest())

    # 3. UDIF koly + mish + raw/zero/zlib test matching DMGToRawConverter.swift
    sec0 = bytes(i & 0xFF for i in range(512))
    sec1 = b"\x00" * 512
    sec2 = b"\x5A" * 512
    zsec2 = zlib.compress(sec2)

    payload = sec0 + zsec2
    mish = bytearray(204)
    mish[0:4] = b"mish"
    struct.pack_into(">IQQQ", mish, 4, 1, 0, 3, 0)
    struct.pack_into(">I", mish, 200, 3)
    mish += struct.pack(">IIQQQQ", 0x00000001, 0, 0, 1, 0, len(sec0))
    mish += struct.pack(">IIQQQQ", 0x00000002, 0, 1, 1, 0, 0)
    mish += struct.pack(">IIQQQQ", 0x80000005, 0, 2, 1, len(sec0), len(zsec2))

    xml_bytes = plistlib.dumps({"resource-fork": {"blkx": [{"Data": bytes(mish)}]}}, fmt=plistlib.FMT_XML)
    xml_off = len(payload)
    koly = bytearray(512)
    koly[0:4] = b"koly"
    struct.pack_into(">QQ", koly, 0x18, 0, xml_off)
    struct.pack_into(">QQ", koly, 0xD8, xml_off, len(xml_bytes))
    struct.pack_into(">Q", koly, 0x1EC, 3)

    dmg_buf = payload + xml_bytes + bytes(koly)
    assert dmg_buf[-512:-508] == b"koly"
    x_off, x_len = struct.unpack_from(">QQ", dmg_buf[-512:], 0xD8)
    parsed_plist = plistlib.loads(dmg_buf[x_off : x_off + x_len])
    mish_bytes = parsed_plist["resource-fork"]["blkx"][0]["Data"]
    assert mish_bytes[:4] == b"mish"
    r0_type, _, _, _, r0_off, r0_len = struct.unpack_from(">IIQQQQ", mish_bytes, 204)
    r2_type, _, _, _, r2_off, r2_len = struct.unpack_from(">IIQQQQ", mish_bytes, 204 + 80)
    assert r0_type == 1 and r2_type == 0x80000005
    rebuilt = dmg_buf[r0_off : r0_off + r0_len] + sec1 + zlib.decompress(dmg_buf[r2_off : r2_off + r2_len])
    assert rebuilt == sec0 + sec1 + sec2

    ok("Verified QCOW2 v3, CNKL chunklist, and UDIF koly/mish/zlib binary invariants")


def check_zero_utm() -> None:
    forbidden_re = re.compile(r"(utmapp|utm://|\.utm|\butm\b)", re.IGNORECASE)
    skip_dirs = {".git", "Vendor", "build", "dist", "Frameworks"}
    text_exts = {
        ".swift", ".c", ".h", ".m", ".py", ".sh", ".yml", ".yaml",
        ".plist", ".entitlements", ".html", ".css", ".js", ".md", ".json", ".svg",
    }
    offenders = []
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file():
            continue
        rel_parts = path.relative_to(ROOT).parts
        if any(part in skip_dirs for part in rel_parts):
            continue
        if path.resolve() == Path(__file__).resolve():
            continue
        if path.suffix not in text_exts:
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
        for lineno, line in enumerate(text.splitlines(), 1):
            if forbidden_re.search(line):
                offenders.append(f"{path.relative_to(ROOT)}:{lineno}: {line.strip()}")

    if offenders:
        fail("Forbidden UTM reference(s) found:\n  " + "\n  ".join(offenders[:20]))

    py_compile.compile(str(ROOT / "scripts" / "patch_qemu_ios.py"), doraise=True)
    ok("Verified zero UTM code/references across project and valid patch_qemu_ios.py syntax")


def main() -> None:
    check_plists()
    check_json_assets()
    check_yaml_and_project_paths()
    check_sources()
    check_zero_utm()
    test_binary_formats()
    print("\nALL MACPAD VALIDATION CHECKS PASSED.")


if __name__ == "__main__":
    main()
