# -*- coding: utf-8 -*-
"""收款截图台账录入：查重 -> 备份 -> 追加 -> 校验。

配合 SoMark 识别结果使用：
  1. 先用 somark_ocr.py 把截图识别成 blocks.json（<table><tr><td>... 每行一笔）
  2. 人工/模型把每行整理成 records JSON
  3. python income_append.py --records rec.json --check     # 只查重、看计划
     python income_append.py --records rec.json --apply     # 备份后写入并校验

records JSON 格式：
{
  "target": "D:\\\\YeslipW\\\\021-Daily\\\\0-Management\\\\3_Income.xlsx",
  "sheet": "2026国华收款",
  "records": [
    {"date": "2026-11-25", "unit": "吉林梅花氨基酸有限责任公司", "kind": "五金",
     "wan": 0.244, "form": "电汇", "source": "img4_x6.png"}
  ]
}

单位名会按 UNIT_ALIASES 归一成台账里的既有叫法（如 通辽梅花生物科技有限公司 -> 通辽梅花）。
金额一律 万元 × 10000 换算成元，用 Decimal 避免浮点误差。
"""

from __future__ import annotations

import argparse
import datetime
import json
import shutil
import sys
from copy import copy
from decimal import Decimal
from pathlib import Path

import openpyxl

# 银行/截图全称 -> 台账里的既有简称。新客户直接写台账里已经在用的名字即可。
UNIT_ALIASES = {
    "黑龙江伊品生物科技有限公司": "黑龙江伊品生物科技有限公司",
    "黑龙江伊品": "黑龙江伊品",
    "舟山华康生物科技有限公司": "舟山华康生物科技有限公司",
    "舟山华康": "舟山华康生物科技有限公司",
    "通辽梅花生物科技有限公司": "通辽梅花",
    "通辽梅花": "通辽梅花",
    "吉林梅花氨基酸有限责任公司": "吉林梅花",
    "吉林梅花": "吉林梅花",
}

# 付款单位归一后，查重时用来配对的关键词（同一关键词视为同一客户）
UNIT_KEYS = [
    ("伊品", "伊品"),
    ("华康", "华康"),
    ("通辽梅花", "通辽梅花"),
    ("吉林梅花", "吉林梅花"),
    ("阜丰", "阜丰"),
    ("嘉吉", "嘉吉"),
    ("益海", "益海"),
]


def unit_key(unit: str) -> str:
    for needle, key in UNIT_KEYS:
        if needle in unit:
            return key
    return unit


def to_yuan(wan) -> Decimal:
    return (Decimal(str(wan)) * Decimal(10000)).quantize(Decimal("0.01"))


def load_rows(ws) -> list[dict]:
    rows = []
    for r in range(3, ws.max_row + 1):
        rows.append(
            {
                "row": r,
                "no": ws.cell(r, 2).value,
                "amt": ws.cell(r, 3).value,
                "unit": str(ws.cell(r, 4).value or ""),
                "date": ws.cell(r, 5).value,
                "form": ws.cell(r, 6).value,
                "note": ws.cell(r, 7).value,
            }
        )
    return rows


def to_date(value) -> datetime.date | None:
    if isinstance(value, datetime.datetime):
        return value.date()
    if isinstance(value, datetime.date):
        return value
    text = str(value or "")[:10]
    try:
        return datetime.datetime.strptime(text, "%Y-%m-%d").date()
    except ValueError:
        return None


def days_apart(a, b) -> int:
    """两个日期相差的天数；任一侧没有日期就当作很远（9999）。"""
    da, db = to_date(a), to_date(b)
    if da is None or db is None:
        return 9999
    return abs((da - db).days)


def plan(
    rows: list[dict], records: list[dict], dedupe_days: int = 30
) -> tuple[list[dict], list[str]]:
    """返回 (要写入的记录, 提醒文案)。

    查重口径（主人 2026-12-14 定）：同一客户 + 同一金额 + 日期相差 ≤ dedupe_days（默认 30 天）
    视为重复，跳过；超过 30 天才算不同笔，照常录入但提醒一句。
    """
    keep: list[dict] = []
    notes: list[str] = []
    for rec in records:
        amount = to_yuan(rec["wan"])
        unit = UNIT_ALIASES.get(rec["unit"], rec["unit"])
        key = unit_key(unit)
        rec = dict(rec)
        rec.update(unit=unit, amount=float(amount), key=key)
        date = datetime.datetime.strptime(rec["date"], "%Y-%m-%d")

        near = [
            r
            for r in rows
            if r["amt"] is not None
            and abs(float(r["amt"]) - float(amount)) < 0.01
            and unit_key(r["unit"]) == key
            and days_apart(r["date"], date) <= dedupe_days
        ]
        if near:
            detail = "、".join(
                f"行{r['row']}（{to_date(r['date'])}，差{days_apart(r['date'], date)}天）"
                for r in near
            )
            notes.append(f"[重复] {rec['date']} {unit} {amount:,.2f} 元 已有 {detail}，跳过")
            continue

        same_amt = [
            r
            for r in rows
            if r["amt"] is not None and abs(float(r["amt"]) - float(amount)) < 0.01
        ]
        for r in same_amt:
            if unit_key(r["unit"]) == key:
                notes.append(
                    f"[同客户同金额，超过{dedupe_days}天] {rec['date']} {unit} {amount:,.2f} 元"
                    f" vs 行{r['row']} {to_date(r['date'])}（差{days_apart(r['date'], date)}天）"
                    f" {r['note'] or ''}".rstrip()
                )
            else:
                notes.append(
                    f"[他单位同金额] {rec['date']} {unit} {amount:,.2f} 元"
                    f" vs 行{r['row']} {r['unit']} {str(r['date'])[:10]}"
                )
        keep.append(rec)
    return keep, notes


def compare_with_backup(backup: Path, target: Path, sheet: str, old_max_row: int) -> list[str]:
    """逐格比对旧文件与新文件的前 old_max_row 行，确认没有把历史数据改坏。

    按「单元格原始内容」比：公式比公式串，值比值。openpyxl 保存会丢掉公式的缓存值，
    所以这里不能用 data_only=True 比较，否则公式行会误报。
    """
    problems: list[str] = []
    a = openpyxl.load_workbook(backup)
    b = openpyxl.load_workbook(target)
    if a.sheetnames != b.sheetnames:
        problems.append("工作表清单发生变化")
        return problems
    wa, wb_ = a[sheet], b[sheet]
    for r in range(1, old_max_row + 1):
        for c in range(1, 9):
            va, vb = wa.cell(r, c).value, wb_.cell(r, c).value
            if va != vb and not (va in (None, "") and vb in (None, "")):
                problems.append(f"行{r} 列{c} 历史值被改动: {va!r} -> {vb!r}")
    return problems


def recalculate_with_excel(path: Path) -> str:
    """用本机 Excel 重算并保存，恢复 openpyxl 写坏的公式缓存值。"""
    try:
        import win32com.client as win32
    except ImportError:
        return "跳过重算：没有 pywin32；用 Excel 打开时会自动重算"
    excel = None
    try:
        excel = win32.DispatchEx("Excel.Application")
        excel.Visible = False
        excel.DisplayAlerts = False
        book = excel.Workbooks.Open(str(path), UpdateLinks=0, ReadOnly=False)
        excel.CalculateFull()
        book.Save()
        book.Close(SaveChanges=False)
        return "已用 Excel 重算并保存（公式缓存值已恢复）"
    except Exception as exc:  # noqa: BLE001
        return f"重算失败（Excel 打开时会自动重算）: {exc}"
    finally:
        if excel is not None:
            try:
                excel.Quit()
            except Exception:  # noqa: BLE001
                pass


def main() -> int:
    ap = argparse.ArgumentParser(description="收款记录查重+录入")
    ap.add_argument("--records", required=True, help="records JSON 路径")
    ap.add_argument("--apply", action="store_true", help="真正写入（默认只查重试算）")
    ap.add_argument("--check", action="store_true", help="只查重试算（默认行为，显式写更清楚）")
    ap.add_argument("--force", action="store_true", help="连完全重复的记录也写入（慎用）")
    ap.add_argument("--no-recalc", action="store_true", help="不用本机 Excel 重算（默认会重算）")
    args = ap.parse_args()

    cfg = json.loads(Path(args.records).read_text(encoding="utf-8"))
    target = Path(cfg["target"])
    sheet = cfg.get("sheet", "2026国华收款")
    dedupe_days = int(cfg.get("dedupe_days", 30))
    records = cfg["records"]
    if not target.exists():
        print(f"错误：目标表不存在 {target}")
        return 2

    lock = target.parent / f"~${target.name}"
    if lock.exists():
        print(f"警告：{lock.name} 存在，文件可能正被 Excel 打开；请先关闭 Excel 再执行。")
        return 2

    wb = openpyxl.load_workbook(target)
    wb_values = openpyxl.load_workbook(target, data_only=True)
    if sheet not in wb.sheetnames:
        print(f"错误：找不到工作表 {sheet}（现有：{', '.join(wb.sheetnames)}）")
        return 2
    ws = wb[sheet]
    # 读值用 data_only 的表：表内 C 列有 =0.63*60000 这类公式
    rows = load_rows(wb_values[sheet])
    old_max_row = ws.max_row
    last_no = max((int(r["no"]) for r in rows if isinstance(r["no"], (int, float))), default=0)

    if not args.force:
        keep, notes = plan(rows, records, dedupe_days)
    else:
        keep, notes = [], []

    print(f"目标: {target}")
    print(f"工作表: {sheet}  现数据到行 {old_max_row}（最大序号 {last_no}）")
    print(f"截图记录 {len(records)} 笔，查重后待写入 {len(keep)} 笔\n")

    if notes:
        print("查重提醒：")
        for n in notes:
            print("  " + n)
        print()

    if not keep:
        print("没有需要写入的记录。")
        return 0

    print("待写入明细：")
    for i, rec in enumerate(keep, start=1):
        print(
            f"  {i}. {rec['date']} {rec['unit']:<24} {rec['kind']:<4} "
            f"{rec['wan']}万 -> {rec['amount']:>10,.2f} 元 {rec['form']}"
        )
    total = sum(Decimal(str(r["amount"])) for r in keep)
    print(f"  合计 {total:,.2f} 元\n")

    if not args.apply:
        print("[试算] 未写盘。确认无误后加 --apply。")
        return 0

    backup = target.with_name(f"{target.stem}.bak-{datetime.datetime.now():%Y%m%d-%H%M%S}{target.suffix}")
    shutil.copy2(target, backup)

    template = {c: ws.cell(old_max_row, c) for c in range(2, 8)}
    start = old_max_row + 1
    for i, rec in enumerate(keep, start=1):
        r = start + i - 1
        ws.cell(r, 2, last_no + i)
        ws.cell(r, 3, rec["amount"])
        ws.cell(r, 4, rec["unit"])
        ws.cell(r, 5, datetime.datetime.strptime(rec["date"], "%Y-%m-%d"))
        ws.cell(r, 6, rec.get("form") or "")
        note = rec.get("kind") or ""
        if rec.get("source"):
            note = f"{note}；截图 {rec['wan']} 万"
        ws.cell(r, 7, note or None)
        for c in range(2, 8):
            cell, tpl = ws.cell(r, c), template[c]
            cell.number_format = tpl.number_format
            cell.font = copy(tpl.font)
            cell.alignment = copy(tpl.alignment)
            cell.border = copy(tpl.border)
            cell.fill = copy(tpl.fill)

    wb.save(target)
    print(f"已写入 {len(keep)} 行（行 {start}-{start + len(keep) - 1}）")
    print(f"备份: {backup}")

    # openpyxl 保存会丢掉公式缓存值，用 Excel 重算一遍再校验
    if not args.no_recalc:
        print(recalculate_with_excel(target))

    # ---- 校验：历史行未被改动 + 新行数值正确 + 行数吻合 ----
    problems = compare_with_backup(backup, target, sheet, old_max_row)
    wb2 = openpyxl.load_workbook(target, data_only=True)
    ws2 = wb2[sheet]
    if ws2.max_row != old_max_row + len(keep):
        problems.append(f"行数不对：期望 {old_max_row + len(keep)}，实际 {ws2.max_row}")
    for i, rec in enumerate(keep, start=1):
        r = start + i - 1
        amt = ws2.cell(r, 3).value
        if amt is None or abs(float(amt) - float(rec["amount"])) > 0.005:
            problems.append(f"行{r} 金额不符: {amt} != {rec['amount']}")
        if str(ws2.cell(r, 4).value or "") != rec["unit"]:
            problems.append(f"行{r} 单位不符: {ws2.cell(r, 4).value} != {rec['unit']}")

    if problems:
        print("\n校验发现问题：")
        for p in problems:
            print("  " + p)
        print(f"请用备份恢复: {backup}")
        return 1
    print("校验通过：历史行未改动，新行金额/单位正确，工作表数量不变。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
