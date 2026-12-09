#!/usr/bin/env python3
"""Unit and optional live-Scala integration tests for SpinalHDL's scala.profile contract."""

from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def sbt_strings(content: str) -> set[str]:
    """Mirror VEdit-Scala's src/profile.cpp sbtStrings() scanner."""
    result: set[str] = set()
    at = 0
    size = len(content)
    while at < size:
        if content.startswith("//", at):
            end = content.find("\n", at + 2)
            at = size if end == -1 else end + 1
        elif content.startswith("/*", at):
            depth = 1
            at += 2
            while depth != 0 and at < size:
                if content.startswith("/*", at):
                    depth += 1
                    at += 2
                elif content.startswith("*/", at):
                    depth -= 1
                    at += 2
                else:
                    at += 1
        elif content.startswith('"""', at):
            end = content.find('"""', at + 3)
            at = size if end == -1 else end + 3
        elif content[at] == '"':
            at += 1
            start = at
            while at < size and content[at] != '"':
                at += 2 if content[at] == "\\" and at + 1 < size else 1
            if at < size:
                result.add(content[start:at])
                at += 1
        else:
            at += 1
    return result


def valid_profile_id(value: str) -> bool:
    alphabet = set("abcdefghijklmnopqrstuvwxyz0123456789-_")
    return (
        1 <= len(value) <= 128
        and all(ch in alphabet for ch in value)
        and value[0] not in ("-", "_")
    )


def select_profile(
    build_sbt_text: str,
    profiles: list[dict[str, object]],
    explicit_marker: str | None = None,
) -> tuple[str | None, str | None]:
    """Mirror VEdit-Scala's src/project_run.cpp sbtRun() profile selection."""
    if explicit_marker is not None:
        name = explicit_marker.rstrip("\n").rstrip("\r")
        if not valid_profile_id(name):
            return None, ".vedit-scala-profile must contain one provider ID."
        matches = [p for p in profiles if p["id"] == name]
        if not matches:
            return None, f"No valid active profile for {name}. Check its VEdit plugin installation."
        return str(matches[0]["id"]), f"Using offline profile {matches[0]['id']}."

    literals = sbt_strings(build_sbt_text) if profiles else set()
    matches = [
        p
        for p in profiles
        if p["detect"] and all(marker in literals for marker in p["detect"])
    ]
    if len(matches) > 1:
        ids = " ".join(sorted(str(p["id"]) for p in matches))
        return None, f"Multiple offline profiles match: {ids}. Select one in .vedit-scala-profile."
    if not matches:
        return None, None
    return str(matches[0]["id"]), f"Using offline profile {matches[0]['id']}."


def bounded_json_nesting(text: str, limit: int = 24) -> bool:
    depth = 0
    in_string = False
    escaped = False
    for ch in text:
        if in_string:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_string = False
        elif ch == '"':
            in_string = True
        elif ch in "{[":
            depth += 1
            if depth > limit:
                return False
        elif ch in "}]":
            if depth == 0:
                return False
            depth -= 1
    return depth == 0 and not in_string


class SpinalHDLProfileDetectionTests(unittest.TestCase):
    def setUp(self) -> None:
        self.spinal_profile = json.loads((ROOT / "plugin/profile.json").read_text(encoding="utf-8"))
        self.chisel_profile = {
            "schema": 1,
            "id": "chisel",
            "detect": ["org.chipsalliance", "chisel"],
        }
        self.example_sbt = (ROOT / "plugin/example/build.sbt").read_text(encoding="utf-8")

    def test_profile_json_respects_scala_reader_bounds(self) -> None:
        raw = (ROOT / "plugin/profile.json").read_text(encoding="utf-8")
        self.assertLessEqual(len(raw.encode("utf-8")), 8192)
        self.assertTrue(bounded_json_nesting(raw, 24))
        self.assertTrue(valid_profile_id(self.spinal_profile["id"]))

    def test_example_build_sbt_auto_detects_spinalhdl(self) -> None:
        literals = sbt_strings(self.example_sbt)
        self.assertIn("com.github.spinalhdl", literals)
        self.assertIn("spinalhdl-core", literals)
        self.assertIn("spinalhdl-lib", literals)
        self.assertIn("2.13.12", literals)
        self.assertIn("1.15.1", literals)

        selected, diag = select_profile(self.example_sbt, [self.spinal_profile])
        self.assertEqual(selected, "spinalhdl")
        self.assertEqual(diag, "Using offline profile spinalhdl.")

        # Coexistence with Chisel must still uniquely match SpinalHDL.
        selected, diag = select_profile(self.example_sbt, [self.chisel_profile, self.spinal_profile])
        self.assertEqual(selected, "spinalhdl")
        self.assertEqual(diag, "Using offline profile spinalhdl.")

    def test_comments_and_multiline_strings_do_not_false_trigger(self) -> None:
        for sbt in (
            '// "com.github.spinalhdl"\nname := "plain"\n',
            '/* "com.github.spinalhdl" */\nname := "plain"\n',
            '/* outer /* inner */ "com.github.spinalhdl" */\nname := "plain"\n',
            'val note = """"com.github.spinalhdl""""\nname := "plain"\n',
        ):
            selected, diag = select_profile(sbt, [self.spinal_profile])
            self.assertIsNone(selected, f"unexpected match for: {sbt!r}")
            self.assertIsNone(diag)

    def test_multi_profile_collision_and_explicit_override(self) -> None:
        combined_sbt = (
            'libraryDependencies ++= Seq(\n'
            '  "com.github.spinalhdl" %% "spinalhdl-core" % "1.15.1",\n'
            '  "org.chipsalliance" %% "chisel" % "7.16.0"\n'
            ')\n'
        )
        selected, diag = select_profile(combined_sbt, [self.spinal_profile, self.chisel_profile])
        self.assertIsNone(selected)
        self.assertEqual(
            diag,
            "Multiple offline profiles match: chisel spinalhdl. Select one in .vedit-scala-profile.",
        )

        # Explicit .vedit-scala-profile resolves ambiguity and works for multi-file builds.
        selected, diag = select_profile(
            combined_sbt, [self.spinal_profile, self.chisel_profile], explicit_marker="spinalhdl\n"
        )
        self.assertEqual(selected, "spinalhdl")
        self.assertEqual(diag, "Using offline profile spinalhdl.")

        selected, diag = select_profile(
            'name := "multi-file-build"\n', [self.spinal_profile], explicit_marker="spinalhdl\r\n"
        )
        self.assertEqual(selected, "spinalhdl")
        self.assertEqual(diag, "Using offline profile spinalhdl.")

    def test_invalid_or_missing_override_marker(self) -> None:
        for bad in ("", "   \n", "../spinalhdl\n", "SpinalHDL\n", "spinalhdl\nextra\n"):
            selected, diag = select_profile(self.example_sbt, [self.spinal_profile], explicit_marker=bad)
            self.assertIsNone(selected)
            self.assertEqual(diag, ".vedit-scala-profile must contain one provider ID.")

        selected, diag = select_profile(self.example_sbt, [], explicit_marker="spinalhdl\n")
        self.assertIsNone(selected)
        self.assertIn("No valid active profile for spinalhdl.", diag or "")


class LiveScalaIntegrationTests(unittest.TestCase):
    """Runs against real VEdit-Scala C++20 binaries when explicitly supplied via env vars."""

    def _make_synthetic_staged_spinalhdl(self, parent: Path) -> Path:
        staged = parent / "spinalhdl"
        shutil.copytree(ROOT / "plugin", staged)
        shutil.copy2(ROOT / "LICENSE", staged / "LICENSE")
        (staged / "seed" / "coursier").mkdir(parents=True)
        (staged / "seed" / "coursier" / "marker").write_text("spinalhdl-synthetic\n", encoding="utf-8")
        (staged / "common-files.sha256").write_text("", encoding="utf-8")
        (staged / "cache-key").write_text("0123456789abcdef\n", encoding="utf-8")
        return staged

    def test_live_profile_config_accepts_staged_and_rejects_escape(self) -> None:
        profile_config = os.environ.get("VEDIT_SCALA_PROFILE_CONFIG")
        if not profile_config:
            self.skipTest("VEDIT_SCALA_PROFILE_CONFIG not set")

        with tempfile.TemporaryDirectory(prefix="vedit-spinal-cfg.") as tmp:
            tmp_path = Path(tmp)
            staged = self._make_synthetic_staged_spinalhdl(tmp_path)
            proc = subprocess.run(
                [profile_config, "spinalhdl", str(staged)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            lines = proc.stdout.splitlines()
            self.assertEqual(len(lines), 7)
            self.assertEqual(lines[0], str((staged / "seed").resolve()))
            self.assertEqual(lines[1], "0123456789abcdef")
            self.assertEqual(lines[2], str((staged / "common-files.sha256").resolve()))
            self.assertEqual(lines[3], str((staged / "example").resolve()))
            self.assertEqual(lines[4], "")
            self.assertEqual(lines[5], "")
            self.assertEqual(lines[6], "ok")

            # Symlink escape of seed outside staged plugin root must be rejected.
            outside = tmp_path / "outside"
            outside.mkdir()
            shutil.rmtree(staged / "seed")
            (staged / "seed").symlink_to(outside)
            escaped = subprocess.run(
                [profile_config, "spinalhdl", str(staged)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(escaped.returncode, 0, "profile-config unexpectedly accepted symlink escape")

    def test_live_vedit_scala_peer_selects_spinalhdl_profile(self) -> None:
        peer = os.environ.get("VEDIT_SCALA_PEER")
        if not peer:
            self.skipTest("VEDIT_SCALA_PEER not set")

        with tempfile.TemporaryDirectory(prefix="vedit-spinal-peer.") as tmp:
            tmp_path = Path(tmp)
            staged = self._make_synthetic_staged_spinalhdl(tmp_path)
            scala_root = tmp_path / "scala"
            (scala_root / "bin").mkdir(parents=True)
            for name in ("sbt", "scala-cli"):
                exe = scala_root / "bin" / name
                exe.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
                exe.chmod(stat.S_IRWXU | stat.S_IRGRP | stat.S_IXGRP | stat.S_IROTH | stat.S_IXOTH)
            project_dir = tmp_path / "counter-proj"
            shutil.copytree(ROOT / "plugin/example", project_dir)

            proc = subprocess.Popen(
                [peer],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
            )
            assert proc.stdin is not None and proc.stdout is not None

            def send(obj: dict[str, object]) -> None:
                proc.stdin.write(json.dumps(obj, separators=(",", ":")) + "\n")
                proc.stdin.flush()

            def recv() -> dict[str, object]:
                line = proc.stdout.readline()
                self.assertTrue(line, "unexpected EOF from vedit-scala peer")
                return json.loads(line)

            try:
                send(
                    {
                        "jsonrpc": "2.0",
                        "id": 1,
                        "method": "initialize",
                        "params": {
                            "protocolVersion": 1,
                            "pluginId": "scala",
                            "pluginRoot": str(scala_root),
                        },
                    }
                )
                for _ in range(2):
                    req = recv()
                    self.assertEqual(req["method"], "command.register")
                    send({"jsonrpc": "2.0", "id": req["id"], "result": None})
                init_res = recv()
                self.assertEqual(init_res, {"jsonrpc": "2.0", "id": 1, "result": {"protocolVersion": 1}})

                send({"jsonrpc": "2.0", "method": "command.invoked", "params": {"id": "run"}})
                ctx_req = recv()
                self.assertEqual(ctx_req["method"], "editor.context")
                send(
                    {
                        "jsonrpc": "2.0",
                        "id": ctx_req["id"],
                        "result": {"projectRoot": str(project_dir), "activePath": None},
                    }
                )

                res_req = recv()
                self.assertEqual(res_req["method"], "resource.list")
                self.assertEqual(res_req["params"], {"key": "scala.profile"})
                send(
                    {
                        "jsonrpc": "2.0",
                        "id": res_req["id"],
                        "result": {
                            "resources": [
                                {
                                    "pluginId": "spinalhdl",
                                    "pluginRoot": str(staged),
                                    "path": str(staged / "profile.json"),
                                }
                            ]
                        },
                    }
                )

                out1 = recv()
                self.assertEqual(out1["method"], "output.append")
                self.assertIn("Using offline profile spinalhdl.", out1["params"]["text"])
                send({"jsonrpc": "2.0", "id": out1["id"], "result": None})

                out2 = recv()
                self.assertEqual(out2["method"], "output.append")
                self.assertIn("Running sbt offline.", out2["params"]["text"])
                send({"jsonrpc": "2.0", "id": out2["id"], "result": None})

                run_req = recv()
                self.assertEqual(run_req["method"], "tool.run")
                params = run_req["params"]
                self.assertEqual(params["program"], str(scala_root / "bin/sbt"))
                self.assertEqual(params["cwd"], str(project_dir))
                self.assertEqual(params["args"], ["-Dsbt.offline=true", "run"])
                self.assertEqual(params["env"]["VEDIT_SCALA_SBT_PROFILE"], "spinalhdl")
                self.assertEqual(params["env"]["VEDIT_SCALA_PROFILE_ROOT"], str(staged.resolve()))
                self.assertEqual(
                    params["env"]["VEDIT_SCALA_PROFILE_DESCRIPTOR"],
                    str((staged / "profile.json").resolve()),
                )
                send({"jsonrpc": "2.0", "id": run_req["id"], "result": {"id": "job-1"}})
                send(
                    {
                        "jsonrpc": "2.0",
                        "method": "tool.exited",
                        "params": {"id": "job-1", "status": "exited", "exitCode": 0},
                    }
                )
                done_out = recv()
                self.assertEqual(done_out["method"], "output.append")
                send({"jsonrpc": "2.0", "id": done_out["id"], "result": None})

                send({"jsonrpc": "2.0", "id": "bye", "method": "shutdown", "params": {}})
                bye = recv()
                self.assertEqual(bye, {"jsonrpc": "2.0", "id": "bye", "result": None})
                self.assertEqual(proc.wait(timeout=5), 0)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5)
                proc.stdin.close()
                proc.stdout.close()
                proc.stderr.close()


if __name__ == "__main__":
    unittest.main()
