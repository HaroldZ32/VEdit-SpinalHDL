#!/usr/bin/env python3
"""Self-tests for protocol/v1.json, docs sync, Schema 2 manifest, profile.json, and version pins."""

from __future__ import annotations

import json
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
import check as conformance  # noqa: E402

ID_RE = re.compile(r"\A[a-z0-9][a-z0-9_-]{0,127}\Z")
VERSION_RE = re.compile(r"\A(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\Z")
GIT_SHA_RE = re.compile(r"\A[0-9a-f]{40}\Z")


def valid_package_path(path: str) -> bool:
    if not path or len(path.encode("utf-8")) > 4095 or "\\" in path:
        return False
    for part in path.split("/"):
        if not part or part in (".", "..") or len(part.encode("utf-8")) > 255:
            return False
        if any(ord(ch) < 0x20 or ord(ch) == 0x7F for ch in part):
            return False
    return True


def resolve_regular_inside(root: Path, relative: str) -> Path:
    if not valid_package_path(relative):
        raise AssertionError(f"invalid package-relative path: {relative!r}")
    target = (root / relative).resolve(strict=True)
    target.relative_to(root)
    if not target.is_file():
        raise AssertionError(f"path is not a regular file: {relative!r}")
    return target


def collect_contributions(root: Path, obj: object, prefix: str = "") -> dict[str, Path]:
    if not isinstance(obj, dict):
        raise AssertionError("contributions must be a JSON object")
    found: dict[str, Path] = {}
    for key, value in obj.items():
        if not isinstance(key, str) or not key or "." in key or any(ord(ch) < 0x20 or ord(ch) == 0x7F for ch in key):
            raise AssertionError(f"invalid contribution key component: {key!r}")
        full = f"{prefix}.{key}" if prefix else key
        if len(full.encode("utf-8")) > 1024:
            raise AssertionError(f"contribution key exceeds 1024 UTF-8 bytes: {full}")
        if isinstance(value, dict):
            found.update(collect_contributions(root, value, full))
        elif isinstance(value, str):
            found[full] = resolve_regular_inside(root, value)
        else:
            raise AssertionError(f"contribution {full} must map to a package-relative path")
    return found


def parse_env_file(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    var_ref = re.compile(r"\$\{([A-Z0-9_]+)\}")
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        key, sep, raw = stripped.partition("=")
        if not sep:
            continue
        raw = raw.strip()
        if raw.startswith('"'):
            end = raw.find('"', 1)
            raw = raw[1:end] if end != -1 else raw[1:]
        else:
            raw = raw.split("#", 1)[0].strip()
        raw = var_ref.sub(lambda match: values.get(match.group(1), match.group(0)), raw)
        values[key.strip()] = raw
    return values


class ProtocolCatalogTests(unittest.TestCase):
    def test_catalog_invariants_and_docs_sync(self) -> None:
        catalog = json.loads((ROOT / "protocol/v1.json").read_text(encoding="utf-8"))
        self.assertEqual(catalog["protocolVersion"], 1)
        self.assertEqual(catalog["jsonrpc"], "2.0")
        self.assertEqual(catalog["limits"]["frameBytes"], 1_048_576)
        self.assertEqual(
            catalog["errors"],
            {
                "parseError": -32700,
                "invalidRequest": -32600,
                "methodNotFound": -32601,
                "invalidParams": -32602,
                "internalError": -32603,
                "unavailable": -32001,
                "conflict": -32002,
                "notFound": -32003,
                "wrongPhase": -32004,
                "limitExceeded": -32005,
            },
        )
        ops = catalog["operations"]
        self.assertIn("resource.list", ops)
        self.assertIn("resource.resolve", ops)
        conformance.check_docs(ROOT / "docs/PLUGIN_PROTOCOL.md", ops)


class ManifestAndAssetsTests(unittest.TestCase):
    def test_spinalhdl_schema2_manifest(self) -> None:
        plugin_root = (ROOT / "plugin").resolve(strict=True)
        manifest_path = plugin_root / "plugin.json"
        self.assertTrue(manifest_path.is_file() and not manifest_path.is_symlink())
        raw = manifest_path.read_bytes()
        self.assertLessEqual(len(raw), 65536)
        data = json.loads(raw.decode("utf-8"))
        self.assertIsInstance(data, dict)

        # Retired native plugin manifest fields must not be present.
        self.assertNotIn("library", data)
        self.assertNotIn("abi", data)
        # Contribution-only sub-plugin must not declare an entrypoint.
        self.assertNotIn("entrypoint", data)

        self.assertEqual(data.get("schema"), 2)
        self.assertEqual(data.get("id"), "spinalhdl")
        self.assertRegex(data["id"], ID_RE)
        self.assertEqual(data.get("name"), "SpinalHDL")
        self.assertNotIn("\x00", data["name"])
        self.assertRegex(data.get("version", ""), VERSION_RE)
        self.assertEqual(data.get("target"), "linux-x86_64")
        self.assertEqual(data.get("runtime"), "vedit-linux-x86_64-v1")

        deps = data.get("dependencies")
        self.assertIsInstance(deps, list)
        self.assertEqual(len(deps), 1)
        dep = deps[0]
        self.assertEqual(dep.get("id"), "scala")
        self.assertRegex(dep.get("version", ""), VERSION_RE)
        self.assertNotEqual(dep["id"], data["id"])

        contributions = collect_contributions(plugin_root, data.get("contributions"))
        self.assertEqual(list(contributions.keys()), ["scala.profile"])
        self.assertEqual(contributions["scala.profile"], (plugin_root / "profile.json").resolve(strict=True))

    def test_profile_descriptor_schema(self) -> None:
        plugin_root = (ROOT / "plugin").resolve(strict=True)
        manifest = json.loads((plugin_root / "plugin.json").read_text(encoding="utf-8"))
        profile_path = plugin_root / "profile.json"
        raw = profile_path.read_bytes()
        self.assertLessEqual(len(raw), 8192)
        profile = json.loads(raw.decode("utf-8"))
        self.assertIsInstance(profile, dict)

        self.assertEqual(profile.get("schema"), 1)
        self.assertEqual(profile.get("id"), manifest["id"])
        self.assertEqual(profile.get("name"), manifest["name"])

        detect = profile.get("detect")
        self.assertIsInstance(detect, list)
        self.assertTrue(1 <= len(detect) <= 32)
        for literal in detect:
            self.assertIsInstance(literal, str)
            self.assertTrue(1 <= len(literal) <= 256)
            self.assertTrue(all(0x20 <= ord(ch) != 0x7F for ch in literal))
        self.assertEqual(detect, ["com.github.spinalhdl"])

        for field in ("seed", "cacheKey", "example", "commonFiles"):
            value = profile.get(field)
            self.assertIsInstance(value, str)
            self.assertTrue(valid_package_path(value), f"invalid {field}: {value!r}")

        # SpinalHDL requires no separate native executable tool.
        self.assertNotIn("tool", profile)
        self.assertTrue((plugin_root / profile["example"]).is_dir())

    def test_required_assets_and_version_pins(self) -> None:
        pins = parse_env_file(ROOT / "scripts/versions.env")
        manifest = json.loads((ROOT / "plugin/plugin.json").read_text(encoding="utf-8"))

        self.assertEqual(manifest["dependencies"], [{"id": pins["SCALA_PLUGIN_ID"], "version": pins["SCALA_PLUGIN_VERSION"]}])
        self.assertRegex(pins["SPINALHDL_UPSTREAM_COMMIT"], GIT_SHA_RE)
        self.assertTrue(pins["SPINALHDL_UPSTREAM_URL"].startswith("https://github.com/SpinalHDL/SpinalHDL/tree/"))
        self.assertTrue(pins["SPINALHDL_UPSTREAM_URL"].endswith(pins["SPINALHDL_UPSTREAM_COMMIT"]))
        self.assertEqual(pins["SPINALHDL_REQUIRED_JAR"], f"spinalhdl-core_2.13-{pins['SPINALHDL_VERSION']}.jar")
        self.assertEqual(pins["SPINALHDL_CORE_COORD"], f"com.github.spinalhdl:spinalhdl-core_2.13:{pins['SPINALHDL_VERSION']}")
        self.assertEqual(pins["SPINALHDL_LIB_COORD"], f"com.github.spinalhdl:spinalhdl-lib_2.13:{pins['SPINALHDL_VERSION']}")

        # Required static repository & package assets.
        self.assertTrue((ROOT / "LICENSE").is_file() and (ROOT / "LICENSE").stat().st_size > 0)
        for rel in (
            "plugin/NOTICE.txt",
            "plugin/licenses/GPL-3.0.txt",
            "plugin/licenses/SpinalHDL-LGPL-3.0.txt",
            "plugin/example/build.sbt",
            "plugin/example/project/build.properties",
            "plugin/example/src/main/scala/CounterMain.scala",
        ):
            path = ROOT / rel
            self.assertTrue(path.is_file() and path.stat().st_size > 0, f"missing or empty asset: {rel}")

        build_sbt = (ROOT / "plugin/example/build.sbt").read_text(encoding="utf-8")
        self.assertIn(f'scalaVersion := "{pins["SPINALHDL_SCALA_VERSION"]}"', build_sbt)
        self.assertIn(f'"com.github.spinalhdl" %% "spinalhdl-core" % "{pins["SPINALHDL_VERSION"]}"', build_sbt)
        self.assertIn(f'"com.github.spinalhdl" %% "spinalhdl-lib" % "{pins["SPINALHDL_VERSION"]}"', build_sbt)

        build_props = (ROOT / "plugin/example/project/build.properties").read_text(encoding="utf-8").strip()
        self.assertEqual(build_props, f"sbt.version={pins['SBT_VERSION']}")

        notice = (ROOT / "plugin/NOTICE.txt").read_text(encoding="utf-8")
        self.assertIn(pins["SPINALHDL_VERSION"], notice)
        self.assertIn(pins["SPINALHDL_UPSTREAM_COMMIT"], notice)
        self.assertIn("LGPL-3.0", notice)

        counter_scala = (ROOT / "plugin/example/src/main/scala/CounterMain.scala").read_text(encoding="utf-8")
        self.assertIn("import spinal.core._", counter_scala)
        self.assertIn('SpinalConfig(targetDirectory = "rtl").generateVerilog(new Counter(8))', counter_scala)
        self.assertIn("SPINALHDL-OK width=8", counter_scala)


if __name__ == "__main__":
    unittest.main()
