"""Offline unit tests for the repository-local installer."""
from __future__ import annotations

import importlib.util
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

MODULE_PATH = Path(__file__).resolve().parents[1] / "install.py"
SPEC = importlib.util.spec_from_file_location("mcp_install", MODULE_PATH)
assert SPEC and SPEC.loader
installer = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(installer)


class InstallerUnitTests(unittest.TestCase):
    def test_config_path_prefers_explicit_path_without_reading_config(self) -> None:
        with patch.dict(os.environ, {installer.CONFIG_ENV: "/env/config.json"}):
            self.assertEqual(installer.config_path("/explicit/config.json"), Path("/explicit/config.json"))
            self.assertEqual(installer.config_path(None), Path("/env/config.json"))

    def test_config_check_hides_values_and_rejects_templates(self) -> None:
        doc = {
            "configVersion": 1,
            "services": {
                "gerrit": {"enabled": True, "baseUrl": "https://gerrit.example.com", "username": "alice", "httpPassword": "secret-marker"},
                "github": {"enabled": True, "baseUrl": "https://github.com", "pat": "real-secret-marker"},
                "jenkins": {"enabled": True, "baseUrl": "https://ci.example.com", "username": "alice", "apiToken": "token-marker"},
                "atlassian": {"enabled": True, "deployment": "cloud", "jiraBaseUrl": "https://yourcompany.atlassian.net", "confluenceBaseUrl": "https://yourcompany.atlassian.net/wiki", "personalAccessToken": "token-marker", "email": "person@real.org"},
            },
        }
        with tempfile.TemporaryDirectory() as td:
            cfg = Path(td) / "mcp.config.json"
            cfg.write_text(__import__("json").dumps(doc), encoding="utf-8")
            with patch("builtins.print") as output:
                self.assertFalse(installer.check_config(cfg))
            rendered = " ".join(str(call.args[0]) for call in output.call_args_list)
            self.assertNotIn("secret-marker", rendered)
            self.assertNotIn("token-marker", rendered)
            doc["services"]["gerrit"]["baseUrl"] = "https://gerrit.internal"
            doc["services"]["github"]["pat"] = "pat-value"
            doc["services"]["jenkins"]["baseUrl"] = "https://ci.internal"
            doc["services"]["atlassian"]["jiraBaseUrl"] = "https://acme.atlassian.net"
            doc["services"]["atlassian"]["confluenceBaseUrl"] = "https://acme.atlassian.net/wiki"
            cfg.write_text(__import__("json").dumps(doc), encoding="utf-8")
            with patch("builtins.print") as output:
                self.assertTrue(installer.check_config(cfg))
            rendered = " ".join(str(call.args[0]) for call in output.call_args_list)
            self.assertNotIn("pat-value", rendered)

    def test_check_config_rejects_invalid_json_without_echo(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            cfg = Path(td) / "secret-path.json"
            cfg.write_text("{not-json", encoding="utf-8")
            with patch("builtins.print") as output:
                self.assertFalse(installer.check_config(cfg))
            self.assertNotIn("not-json", " ".join(str(c.args) for c in output.call_args_list))

    def test_dependency_paths_preserve_windows_and_linux_layouts(self) -> None:
        with patch.object(installer.os, "name", "nt"):
            win = dict(installer.dependency_paths())
        self.assertIn("Scripts", str(win["gerrit"]))
        self.assertTrue(str(win["github"]).endswith("github-mcp-server.exe"))
        with patch.object(installer.os, "name", "posix"):
            linux = dict(installer.dependency_paths())
        self.assertTrue(str(linux["gerrit"]).endswith("venv/bin/python"))
        self.assertTrue(str(linux["github"]).endswith("github-mcp-server"))
        self.assertTrue(str(linux["jenkins"]).endswith("mcp-jenkins" + os.sep + "node_modules"))
        self.assertTrue(str(linux["atlassian"]).endswith("venv/bin/python"))

    def test_registry_drives_service_contract(self) -> None:
        self.assertEqual(installer.SERVICES, ("gerrit", "github", "jenkins", "atlassian"))
        self.assertEqual(
            installer.SERVICE_IDS,
            ("mcp-gerrit", "mcp-github", "mcp-jenkins", "mcp-atlassian"),
        )
        self.assertEqual(installer.required_fields("gerrit"), ("baseUrl", "username", "httpPassword"))
        self.assertEqual(installer.required_fields("github"), ("baseUrl", "pat"))
        self.assertEqual(installer.required_fields("jenkins"), ("baseUrl", "username", "apiToken"))
        self.assertEqual(
            installer.required_fields("atlassian"),
            ("deployment", "jiraBaseUrl", "confluenceBaseUrl", "personalAccessToken"),
        )

    def test_load_registry_requires_nonempty_services_array(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            broken = Path(td) / "services.json"
            broken.write_text('{"services": []}', encoding="utf-8")
            with patch.object(installer, "REGISTRY", broken):
                with self.assertRaisesRegex(RuntimeError, "services"):
                    installer.load_registry()

    def test_install_refuses_missing_ensurepip_before_creating_venv(self) -> None:
        req = installer.ROOT / "mcp-gerrit" / "requirements.txt"
        venv = installer.ROOT / "mcp-gerrit" / "venv"
        py = venv / "bin" / "python"
        with patch.object(Path, "is_file", autospec=True, side_effect=lambda self: self == req):
            with patch.object(installer.subprocess, "run", return_value=type("Result", (), {"returncode": 1})()) as run:
                with self.assertRaisesRegex(RuntimeError, "缺少 ensurepip"):
                    installer.install_python("gerrit")
        run.assert_called_once()
        self.assertEqual(run.call_args.args[0][1:3], ["-m", "ensurepip"])

    def test_check_returns_blocked_when_dependency_is_missing(self) -> None:
        with patch.object(sys, "argv", ["install.py", "check"]):
            with patch.object(installer.shutil, "which", return_value="/usr/bin/fake"):
                with patch.object(installer, "config_path", return_value=Path("/config")):
                    with patch.object(installer, "check_config", return_value=True):
                        with patch.object(installer, "dependency_paths", return_value=(("gerrit", Path("/missing")),)):
                            with patch.object(Path, "exists", return_value=False):
                                with patch("builtins.print"):
                                    self.assertEqual(installer.main(), 2)

    def test_config_check_never_calls_service_or_installer(self) -> None:
        with patch.object(installer, "run", side_effect=AssertionError("unexpected subprocess")):
            with tempfile.TemporaryDirectory() as td:
                cfg = Path(td) / "absent.json"
                self.assertFalse(installer.check_config(cfg))


if __name__ == "__main__":
    unittest.main(verbosity=2)
