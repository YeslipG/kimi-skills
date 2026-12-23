#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SoMark 手写识别封装（PDF / 图片 -> Markdown + 逐块坐标 JSON）。

为什么要这个脚本：
- SoMark 是手写识别的第一顺位引擎，本脚本负责提交、轮询、落盘，并把 API 的
  逐块结果整理成模型好读的 blocks.json（带 bbox），供后续「结构化 -> 算式复核 ->
  数位对位 -> 可疑区域裁切复核」使用。
- PDF 默认先自己用 PyMuPDF 以 4 倍渲染成 PNG 再逐页送 SoMark，这样返回的 bbox
  与本地页面图像素坐标完全一致，裁切复核不会错位。

产出（-o 输出目录）：
  <stem>.md             SoMark Markdown
  <stem>.json           完整 API 响应（原始，可追溯）
  <stem>.blocks.json    逐块文本 + bbox + page_size（模型主要看这个）
  <stem>.pages.md       按「## 第 N 页」分页拼好的文本
  pages/<stem>/page-01.png ...   PDF 渲染出的页面图（裁切复核用）
  ocr_manifest.json     本次运行索引：输入、参数、每页成败与耗时

用法：
  python somark_ocr.py -f "C:\\path\\对账单.jpg" -o "D:\\DaliyWork\\ocr\\对账单"
  python somark_ocr.py -d "C:\\path\\截图目录" -o "D:\\DaliyWork\\ocr\\截图"
  python somark_ocr.py -f "C:\\path\\会议记录.pdf" -o out --scale 4
  python somark_ocr.py --check    # 只检查 key / 依赖

Key 解析顺序：环境变量 SOMARK_API_KEY -> Windows 用户环境变量(注册表 HKCU\\Environment)。
所以 Orca 里长驻的进程即使没继承到新写的用户变量，也能正常工作。
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

IMAGE_EXT = {
    ".png", ".jpg", ".jpeg", ".bmp", ".tiff", ".tif", ".jp2", ".dib",
    ".ppm", ".pgm", ".pbm", ".gif", ".heic", ".heif", ".webp",
    ".xpm", ".tga", ".dds", ".xbm",
}
DOC_EXT = {".pdf", ".doc", ".docx", ".ppt", ".pptx"}
SUPPORTED = IMAGE_EXT | DOC_EXT

DEFAULT_BASE_URL = "https://somark.cn/api/v1"
MAX_UPLOAD_MB = 200


# --------------------------------------------------------------------------- #
# 环境 / 配置
# --------------------------------------------------------------------------- #
def _registry_env(name: str) -> str:
    """读 Windows 用户环境变量（长驻进程没继承到新变量时的兜底）。"""
    if os.name != "nt":
        return ""
    try:
        import winreg

        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Environment") as key:
            value, _ = winreg.QueryValueEx(key, name)
        return str(value or "")
    except OSError:
        return ""


def resolve_api_key() -> str:
    for name in ("SOMARK_API_KEY", "SOMARK_APIKEY"):
        value = os.environ.get(name, "").strip()
        if value:
            return value
    for _ in range(2):  # 注册表再读一次，兼容刚写入未广播的情况
        value = _registry_env("SOMARK_API_KEY").strip()
        if value:
            return value
        time.sleep(0.2)
    return ""


def resolve_base_url(cli_value: str) -> str:
    for candidate in (
        cli_value,
        os.environ.get("SOMARK_BASE_URL", ""),
        os.environ.get("SOMARK_API_BASE_URL", ""),
        _registry_env("SOMARK_BASE_URL"),
        _registry_env("SOMARK_API_BASE_URL"),
    ):
        if candidate and candidate.strip():
            return candidate.strip().rstrip("/")
    return DEFAULT_BASE_URL


def mask(value: str) -> str:
    if not value:
        return "(未设置)"
    return f"{value[:6]}…{value[-4:]}(len={len(value)})" if len(value) > 12 else "(已设置)"


# --------------------------------------------------------------------------- #
# HTTP（用标准库，避免 aiohttp 依赖缺失）
# --------------------------------------------------------------------------- #
def _post_multipart(
    url: str,
    fields: list[tuple[str, str]],
    file_field: str,
    file_path: Path,
    timeout: int = 180,
) -> tuple[int, str]:
    boundary = f"----somark{int(time.time() * 1000)}"
    body = bytearray()
    for name, value in fields:
        body += f"--{boundary}\r\n".encode()
        body += f'Content-Disposition: form-data; name="{name}"\r\n\r\n'.encode()
        body += str(value).encode("utf-8") + b"\r\n"
    body += f"--{boundary}\r\n".encode()
    body += (
        f'Content-Disposition: form-data; name="{file_field}"; '
        f'filename="{file_path.name}"\r\n'
    ).encode("utf-8")
    body += b"Content-Type: application/octet-stream\r\n\r\n"
    body += file_path.read_bytes() + b"\r\n"
    body += f"--{boundary}--\r\n".encode()

    request = urllib.request.Request(
        url,
        data=bytes(body),
        headers={
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "Accept": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.status, response.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read().decode("utf-8", "replace")


def _post_form(url: str, fields: dict[str, str], timeout: int = 60) -> tuple[int, str]:
    data = urllib.parse.urlencode(fields).encode()
    request = urllib.request.Request(
        url,
        data=data,
        headers={
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.status, response.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read().decode("utf-8", "replace")


async def submit_task(
    file_path: Path,
    api_key: str,
    output_formats: list[str],
    element_formats: dict[str, str],
    feature_config: dict[str, bool],
    async_url: str,
) -> str:
    fields: list[tuple[str, str]] = [("api_key", api_key)]
    fields += [("output_formats", name) for name in output_formats]
    fields += [
        ("element_formats", json.dumps(element_formats, ensure_ascii=False)),
        ("feature_config", json.dumps(feature_config, ensure_ascii=False)),
    ]
    last_error = ""
    for attempt in range(1, 4):
        status, text = await asyncio.to_thread(
            _post_multipart, async_url, fields, "file", file_path
        )
        if status == 200:
            try:
                body = json.loads(text)
            except json.JSONDecodeError:
                raise RuntimeError(f"SoMark 返回非 JSON: {text[:200]}")
            code = body.get("code")
            if code == 1107:
                raise RuntimeError("SoMark 拒绝该 API Key（code=1107），请检查 SOMARK_API_KEY")
            task_id = (body.get("data") or {}).get("task_id")
            if not task_id:
                raise RuntimeError(f"响应中缺少 task_id: {text[:300]}")
            return str(task_id)
        last_error = f"[{status}] {text[:300]}"
        if status in (429, 500, 502, 503, 504) and attempt < 3:
            await asyncio.sleep(3 * attempt)
            continue
        raise RuntimeError(f"提交任务失败 {last_error}")


async def poll_task(
    task_id: str,
    api_key: str,
    check_url: str,
    interval: float = 2.0,
    max_wait: int = 1200,
) -> dict[str, Any]:
    deadline = time.time() + max_wait
    while time.time() < deadline:
        await asyncio.sleep(interval)
        status, text = await asyncio.to_thread(
            _post_form, check_url, {"api_key": api_key, "task_id": task_id}
        )
        if status != 200:
            continue
        try:
            body = json.loads(text)
        except json.JSONDecodeError:
            continue
        data = body.get("data") or {}
        state = data.get("status")
        if state == "FAILED":
            raise RuntimeError(
                f"SoMark 任务失败: {json.dumps(data, ensure_ascii=False)[:500]}"
            )
        if state == "SUCCESS":
            return body
    raise RuntimeError(f"轮询超时（{max_wait}s）: task_id={task_id}")


# --------------------------------------------------------------------------- #
# 结果整理
# --------------------------------------------------------------------------- #
def normalize_blocks(api_response: dict[str, Any], label: str) -> dict[str, Any]:
    data = api_response.get("data") or {}
    outputs = ((data.get("result") or {}).get("outputs")) or {}
    document = outputs.get("json") or {}
    pages: list[dict[str, Any]] = []
    for index, page in enumerate(document.get("pages") or []):
        size = page.get("page_size") or {}
        blocks = []
        for block in page.get("blocks") or []:
            blocks.append(
                {
                    "idx": block.get("idx"),
                    "type": block.get("type"),
                    "bbox": block.get("bbox"),
                    "text": (block.get("content") or "").strip(),
                }
            )
        pages.append(
            {
                "page": page.get("page_num", index),
                "size": {"w": size.get("w"), "h": size.get("h")},
                "blocks": blocks,
            }
        )
    return {"file": label, "metadata": data.get("metadata") or {}, "pages": pages}


def pages_markdown(blocks_doc: dict[str, Any]) -> str:
    lines: list[str] = []
    for page in blocks_doc.get("pages") or []:
        lines.append(f"## 第 {int(page.get('page', 0)) + 1} 页")
        lines.append("")
        for block in page.get("blocks") or []:
            text = (block.get("text") or "").strip()
            if text:
                lines.append(text)
                lines.append("")
    return "\n".join(lines).strip() + "\n"


def render_pdf_pages(pdf_path: Path, out_dir: Path, scale: float) -> list[Path]:
    try:
        import fitz  # PyMuPDF
    except ImportError as exc:  # pragma: no cover
        raise RuntimeError("需要 PyMuPDF 渲染 PDF 页面：pip install pymupdf") from exc

    page_dir = out_dir / "pages" / pdf_path.stem
    page_dir.mkdir(parents=True, exist_ok=True)
    files: list[Path] = []
    with fitz.open(pdf_path) as doc:
        matrix = fitz.Matrix(scale, scale)
        for no, page in enumerate(doc, start=1):
            target = page_dir / f"page-{no:02d}.png"
            if not target.exists():
                page.get_pixmap(matrix=matrix).save(str(target))
            files.append(target)
    return files


# --------------------------------------------------------------------------- #
# 主流程
# --------------------------------------------------------------------------- #
def collect_inputs(path: Path) -> list[Path]:
    if not path.exists():
        raise FileNotFoundError(f"路径不存在: {path}")
    if path.is_file():
        if path.suffix.lower() not in SUPPORTED:
            raise ValueError(f"不支持的格式: {path.suffix}")
        return [path]
    files = sorted(p for p in path.iterdir() if p.is_file() and p.suffix.lower() in SUPPORTED)
    if not files:
        raise ValueError(f"目录里没有可解析的文件: {path}")
    return files


async def run_one(
    source: Path,
    out_dir: Path,
    api_key: str,
    base_url: str,
    output_formats: list[str],
    element_formats: dict[str, str],
    feature_config: dict[str, bool],
    scale: float,
    pdf_mode: str,
) -> dict[str, Any]:
    start = time.time()
    entry: dict[str, Any] = {"input": str(source), "pages": []}
    async_url = f"{base_url}/parse/async"
    check_url = f"{base_url}/parse/async_check"

    jobs: list[tuple[Path, str]] = []  # (要上传的文件, 输出前缀)
    try:
        if source.suffix.lower() == ".pdf" and pdf_mode == "pages":
            page_files = render_pdf_pages(source, out_dir, scale)
            jobs = [(p, f"{source.stem}-p{i:02d}") for i, p in enumerate(page_files, start=1)]
        else:
            jobs = [(source, source.stem)]

        for upload, prefix in jobs:
            size_mb = upload.stat().st_size / (1024 * 1024)
            if size_mb > MAX_UPLOAD_MB:
                raise RuntimeError(
                    f"{upload.name} 超过 {MAX_UPLOAD_MB}MB（{size_mb:.1f}MB），请先拆分"
                )
            print(f"  提交 {upload.name} …")
            task_id = await submit_task(
                upload, api_key, output_formats, element_formats, feature_config, async_url
            )
            response = await poll_task(task_id, api_key, check_url)

            outputs = ((response.get("data") or {}).get("result") or {}).get("outputs") or {}
            markdown = outputs.get("markdown") or ""
            if markdown:
                (out_dir / f"{prefix}.md").write_text(markdown, encoding="utf-8")
            (out_dir / f"{prefix}.json").write_text(
                json.dumps(response, ensure_ascii=False, indent=2), encoding="utf-8"
            )
            blocks_doc = normalize_blocks(response, upload.name)
            (out_dir / f"{prefix}.blocks.json").write_text(
                json.dumps(blocks_doc, ensure_ascii=False, indent=2), encoding="utf-8"
            )
            text_md = pages_markdown(blocks_doc)
            if text_md.strip():
                (out_dir / f"{prefix}.pages.md").write_text(text_md, encoding="utf-8")

            page_count = (blocks_doc.get("metadata") or {}).get("page_num", 0)
            entry["pages"].append(
                {
                    "upload": str(upload),
                    "prefix": prefix,
                    "task_id": task_id,
                    "page_num": page_count,
                    "markdown": str(out_dir / f"{prefix}.md"),
                    "blocks": str(out_dir / f"{prefix}.blocks.json"),
                }
            )
            print(f"    完成 task_id={task_id} 页数={page_count}")
        entry["status"] = "success"
    except Exception as exc:  # noqa: BLE001
        entry["status"] = "failed"
        entry["error"] = str(exc)
        print(f"    失败: {exc}")
    entry["elapsed_seconds"] = round(time.time() - start, 2)
    return entry


def check_env(api_key: str, base_url: str) -> None:
    print(f"SOMARK_API_KEY : {mask(api_key)}")
    print(f"base_url       : {base_url}")
    try:
        import fitz  # noqa: F401

        print("PyMuPDF        : 可用")
    except ImportError:
        print("PyMuPDF        : 缺失（PDF 分页渲染不可用）")
    try:
        import PIL  # noqa: F401

        print("Pillow         : 可用")
    except ImportError:
        print("Pillow         : 缺失（裁切复核用不了）")


def main() -> int:
    parser = argparse.ArgumentParser(description="SoMark 手写识别封装")
    parser.add_argument("-f", "--file", help="手写图片或 PDF 路径")
    parser.add_argument("-d", "--dir", help="目录路径（批量识别其中的图片/PDF）")
    parser.add_argument("-o", "--output", default="", help="输出目录，默认 <输入名>.somark")
    parser.add_argument("--scale", type=float, default=4.0, help="PDF 渲染倍数，默认 4")
    parser.add_argument(
        "--pdf-mode",
        choices=["pages", "document"],
        default="pages",
        help="pages=先渲染成 4 倍 PNG 逐页识别（bbox 与本地图一致，推荐）；"
        "document=PDF 整篇一次提交（省调用次数，印刷体大文件用）",
    )
    parser.add_argument("--base-url", default="", help="覆盖 SoMark API base url")
    parser.add_argument("--check", action="store_true", help="只检查 key 与依赖")
    args = parser.parse_args()

    api_key = resolve_api_key()
    base_url = resolve_base_url(args.base_url)

    if args.check or not (args.file or args.dir):
        check_env(api_key, base_url)
        if not api_key:
            print("\n缺少 SOMARK_API_KEY：在 PowerShell 里设置用户变量后重开终端，")
            print('  setx SOMARK_API_KEY "sk-..."')
            return 2
        if args.check:
            return 0

    if not api_key:
        print("错误：没有找到 SOMARK_API_KEY（环境变量或 HKCU\\Environment 都没有）")
        print('请先执行：setx SOMARK_API_KEY "sk-..."，然后重开终端')
        return 2

    source = Path(args.file or args.dir).resolve()
    out_dir = Path(args.output).resolve() if args.output else source.with_suffix(".somark")
    out_dir.mkdir(parents=True, exist_ok=True)

    try:
        files = collect_inputs(source)
    except (FileNotFoundError, ValueError) as exc:
        print(f"错误：{exc}")
        return 2

    print(f"待识别 {len(files)} 个文件 -> {out_dir}")
    print(f"base_url={base_url}  pdf_mode={args.pdf_mode}  scale={args.scale}")

    output_formats = ["markdown", "json"]
    element_formats = {"image": "url", "formula": "latex", "table": "html", "cs": "image"}
    feature_config = {
        "enable_text_cross_page": False,
        "enable_table_cross_page": False,
        "enable_title_level_recognition": False,
        "enable_inline_image": True,
        "enable_table_image": True,
        "enable_image_understanding": True,
        "keep_header_footer": False,
    }

    async def _run() -> list[dict[str, Any]]:
        results = []
        for path in files:
            print(f"\n[{path.name}]")
            results.append(
                await run_one(
                    path,
                    out_dir,
                    api_key,
                    base_url,
                    output_formats,
                    element_formats,
                    feature_config,
                    args.scale,
                    args.pdf_mode,
                )
            )
        return results

    results = asyncio.run(_run())

    manifest = {
        "input": str(source),
        "output_dir": str(out_dir),
        "base_url": base_url,
        "pdf_mode": args.pdf_mode,
        "scale": args.scale,
        "results": results,
    }
    (out_dir / "ocr_manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8"
    )

    ok = sum(1 for r in results if r.get("status") == "success")
    print(f"\n完成：成功 {ok} / {len(results)}")
    print(f"索引：{out_dir / 'ocr_manifest.json'}")
    return 0 if ok == len(results) else 1


if __name__ == "__main__":
    sys.exit(main())
