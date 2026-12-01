#!/usr/bin/env python3
"""Install isolated MCP service dependencies and run the bounded read-only suite.

This installer never writes global Python/Node locations and never edits MCP config.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import platform
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG_ENV = "MCP_SUITE_CONFIG"
REGISTRY = ROOT / "scripts" / "lib" / "services.json"
SCHEMA = ROOT / "mcp.config.schema.json"
PLACEHOLDER = re.compile(r"^\s*<.*>\s*$")
TEMPLATE_VALUE = re.compile(r"example\.(?:com|net)|yourcompany|zhangsan|your-name|your-company", re.IGNORECASE)


def load_registry() -> dict[str, dict]:
    """Linux/Bash 服务注册表（唯一数据源）；本脚本不再硬编码服务清单。"""
    try:
        doc = json.loads(REGISTRY.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"服务注册表不可读取：{REGISTRY.relative_to(ROOT)}（{exc.__class__.__name__}）")
    services = doc.get("services") if isinstance(doc, dict) else None
    if not isinstance(services, list) or not services:
        raise RuntimeError("服务注册表缺少非空 services 数组：scripts/lib/services.json")
    by_key: dict[str, dict] = {}
    for svc in services:
        if not isinstance(svc, dict) or not svc.get("configKey") or not svc.get("id"):
            raise RuntimeError("服务注册表条目缺少 id / configKey")
        by_key[svc["configKey"]] = svc
    return by_key


SERVICES_BY_KEY = load_registry()
SERVICES = tuple(SERVICES_BY_KEY)
SERVICE_IDS = tuple(svc["id"] for svc in SERVICES_BY_KEY.values())
SERVICE_KEY_BY_ID = {svc["id"]: key for key, svc in SERVICES_BY_KEY.items()}


def run(args: list[str], *, cwd: Path = ROOT, check: bool = True) -> int:
    print("[install] " + " ".join(str(arg) for arg in args if "token" not in str(arg).lower()))
    return subprocess.run(args, cwd=cwd, check=check).returncode


def config_path(value: str | None) -> Path:
    raw = value or os.environ.get(CONFIG_ENV) or str(ROOT / "mcp.config.json")
    path = Path(raw).expanduser()
    return path if path.is_absolute() else ROOT / path


def dependency_paths() -> tuple[tuple[str, Path], ...]:
    nt = os.name == "nt"
    out: list[tuple[str, Path]] = []
    for key, svc in SERVICES_BY_KEY.items():
        sid, stack = svc["id"], svc["stack"]
        if stack == "python":
            out.append((key, ROOT / sid / "venv" / ("Scripts/python.exe" if nt else "bin/python")))
        elif stack == "node":
            out.append((key, ROOT / sid / "node_modules"))
        elif isinstance(svc.get("binaryPath"), str) and svc["binaryPath"]:
            out.append((key, ROOT / (svc["binaryPath"] + (".exe" if nt else ""))))
    return tuple(out)


def required_fields(key: str) -> tuple[str, ...]:
    """必填字段以统一配置 Schema 为契约（definitions.<配置段>.required，排除 enabled）。"""
    doc = json.loads(SCHEMA.read_text(encoding="utf-8"))
    fields = doc.get("definitions", {}).get(key, {}).get("required", [])
    return tuple(f for f in fields if isinstance(f, str) and f != "enabled")


def check_config(path: Path) -> bool:
    if not path.is_file():
        print(f"[配置缺失] {path}；请复制 mcp.config.sample.json 为本地配置并填写服务凭证。")
        return False
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError):
        print("[配置错误] 配置文件不可读或不是有效 JSON；不会输出其内容。")
        return False
    if not isinstance(doc, dict) or doc.get("configVersion") != 1 or not isinstance(doc.get("services"), dict):
        print("[配置错误] 配置顶层结构不符合 configVersion=1 / services 对象契约；不会输出字段值。")
        return False
    errors = []
    for key in SERVICES:
        section = doc["services"].get(key)
        if not isinstance(section, dict):
            errors.append(key)
            continue
        if not isinstance(section.get("enabled"), bool):
            errors.append(f"{key}.enabled 必须为布尔值")
            continue
        if section.get("enabled") is True:
            required = required_fields(key)
            def filled(value: object) -> bool:
                if not isinstance(value, str):
                    return False
                text = value.strip()
                return bool(text) and not PLACEHOLDER.fullmatch(text) and not TEMPLATE_VALUE.search(text)
            missing = [field for field in required if not filled(section.get(field))]
            if key == "atlassian" and section.get("deployment") == "cloud" and not filled(section.get("email")):
                missing.append("email")
            if missing:
                errors.append(f"{key} 缺少必填字段：{', '.join(missing)}")
    if errors:
        print("[配置错误] " + "；".join(errors) + "。字段值已隐藏。")
        return False
    print("[配置通过] 结构有效；凭证内容未显示。")
    return True


def install_python(service: str) -> None:
    req = ROOT / f"mcp-{service}" / "requirements.txt"
    venv = ROOT / f"mcp-{service}" / "venv"
    if not req.is_file():
        raise RuntimeError(f"依赖清单缺失：{req.relative_to(ROOT)}")
    py = venv / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
    if not py.is_file():
        probe = subprocess.run([sys.executable, "-m", "ensurepip", "--version"], cwd=ROOT, capture_output=True, text=True, check=False)
        if probe.returncode != 0:
            raise RuntimeError("当前 Python 缺少 ensurepip，无法创建隔离 venv；请由系统管理员安装匹配版本的 python3-venv 后重试。安装器不会修改系统包。")
        run([sys.executable, "-m", "venv", str(venv)])
    run([str(py), "-m", "pip", "install", "--disable-pip-version-check", "-r", str(req)])


def install_node(service: str) -> None:
    npm = shutil.which("npm") or shutil.which("npm.cmd")
    if not npm:
        raise RuntimeError("找不到 npm；请安装 Node.js 并确认 npm 在 PATH。")
    package = ROOT / f"mcp-{service}"
    lock = package / "package-lock.json"
    if not lock.is_file():
        raise RuntimeError(f"mcp-{service}/package-lock.json 缺失，拒绝无锁安装。")
    run([npm, "ci", "--no-audit", "--no-fund"], cwd=package)


def install_binary(service: str) -> None:
    if platform.system() != "Linux":
        print(f"[跳过] {service} 官方二进制脚本仅用于 Linux；Windows 请使用对应 setup-*.ps1。")
        return
    script = ROOT / f"mcp-{service}" / f"setup-{service}-mcp.sh"
    if not script.is_file():
        raise RuntimeError(f"{service} 官方二进制安装脚本缺失：{script.relative_to(ROOT)}")
    run(["bash", str(script)])


def install_all(targets: tuple[str, ...] | None = None) -> None:
    if platform.system() not in ("Linux", "Windows"):
        raise RuntimeError(f"当前平台未声明支持：{platform.system()}")
    if not shutil.which("node") and not shutil.which("node.exe"):
        raise RuntimeError("找不到 Node.js；请安装 Node.js 并确认 node 在 PATH。")
    if not shutil.which("python3") and not shutil.which("python") and not shutil.which("python.exe"):
        raise RuntimeError("找不到 Python；请安装 Python 3 并确认其在 PATH。")
    for key, svc in SERVICES_BY_KEY.items():
        if targets is not None and key not in targets:
            continue
        stack = svc.get("stack")
        if stack == "python":
            install_python(key)
        elif stack == "node":
            install_node(key)
        elif stack == "binary":
            install_binary(key)


def test(config: Path, service: str | None, timeout_ms: int) -> int:
    runner = ROOT / "scripts" / "tests" / "lib" / "mcp-stdio-test.mjs"
    node = shutil.which("node") or shutil.which("node.exe")
    if not node:
        raise RuntimeError("找不到 Node.js；无法运行 Node 自检器。")
    args = [node, str(runner), "--timeout-ms", str(timeout_ms)]
    if service:
        args.extend(["--service", service])
    env = os.environ.copy()
    env[CONFIG_ENV] = str(config)
    env["PYTHONUTF8"] = "1"
    return subprocess.run(args, cwd=ROOT, env=env, check=False).returncode


def main() -> int:
    parser = argparse.ArgumentParser(description="MCP Ubuntu/Windows 隔离依赖安装、配置检查与只读测试")
    parser.add_argument("command", choices=("check", "install", "test", "all"), help="check=仅检查，install=依赖安装，test=只读用例，all=安装后检查")
    parser.add_argument("--config", help="统一配置路径；不传时使用 MCP_SUITE_CONFIG 或仓库根 mcp.config.json")
    parser.add_argument("--service", choices=SERVICE_IDS, help="仅针对指定服务安装/检查/测试")
    parser.add_argument("--timeout-ms", type=int, default=12000)
    parser.add_argument("--structural", action="store_true", help="仅运行不触网的结构检查")
    args = parser.parse_args()
    if args.timeout_ms < 1000 or args.timeout_ms > 120000:
        parser.error("--timeout-ms 必须在 1000 到 120000 之间")
    target_key = SERVICE_KEY_BY_ID.get(args.service) if args.service else None
    targets = (target_key,) if target_key else None
    cfg = config_path(args.config)
    if args.command == "check":
        runtime_missing = False
        if shutil.which("node") is None and shutil.which("node.exe") is None:
            print("[运行时缺失] Node.js 未在 PATH 中。")
            runtime_missing = True
        if shutil.which("python3") is None and shutil.which("python") is None and shutil.which("python.exe") is None:
            print("[运行时缺失] Python 3 未在 PATH 中。")
            runtime_missing = True
        config_ok = check_config(cfg)
        deps_ready = True
        for service, path in dependency_paths():
            if targets is not None and service not in targets:
                continue
            status = "就绪" if path.exists() else "缺失"
            print(f"[依赖] {service}: {status}")
            deps_ready = deps_ready and path.exists()
        return 0 if config_ok and deps_ready and not runtime_missing else 2
    if args.command == "test":
        if args.structural:
            node = shutil.which("node") or shutil.which("node.exe")
            if not node:
                raise RuntimeError("找不到 Node.js；无法运行结构自检器。")
            test_args = [node, str(ROOT / "scripts" / "tests" / "lib" / "mcp-stdio-test.mjs"), "--structural", "--timeout-ms", str(args.timeout_ms)]
            if args.service:
                test_args.extend(["--service", args.service])
            return run(test_args, check=False)
        if not check_config(cfg):
            return 2
        return test(cfg, args.service, args.timeout_ms)
    if args.command in ("install", "all"):
        install_all(targets)
    if args.command == "all":
        config_ok = check_config(cfg)
        deps_ready = True
        for service, path in dependency_paths():
            if targets is not None and service not in targets:
                continue
            ready = path.exists()
            status = "就绪" if ready else "缺失"
            print(f"[依赖] {service}: {status}")
            deps_ready = deps_ready and ready
        return 0 if config_ok and deps_ready else 2
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, subprocess.CalledProcessError, RuntimeError) as exc:
        print(f"[install] 失败：{exc}", file=sys.stderr)
        raise SystemExit(1)
