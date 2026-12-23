"""Match receipt records between two spreadsheets and report differences.

Usage:
  python reconcile.py <company.xls> <customer.xls> --keyword 阜丰 [--sheet "26国华收款表"]
                      [--date-a 日期] [--amount-a 贷方] [--date-b 日期] [--amount-b 贷方]
                      [--out 对账差异.xlsx]

Matching: exact date+amount pairs first, then same-date amounts within 1 yuan
(rounding), then same amount on different dates (suspected). Everything left
over is reported as only-in-A / only-in-B. Full detail is always written out.
"""
import argparse
from datetime import datetime
from pathlib import Path

import pandas as pd


def load_records(path, keyword, sheet, date_col, amount_col):
    sheets = pd.read_excel(path, sheet_name=sheet, header=None)
    if not isinstance(sheets, dict):
        sheets = {sheet or 0: sheets}
    records = []
    for sheet_name, raw in sheets.items():
        header_idx = None
        for i in range(min(20, len(raw))):
            row = raw.iloc[i].astype(str)
            if row.str.contains("日期").any() and row.str.contains("金额|借方|贷方").any():
                header_idx = i
                break
        if header_idx is None:
            continue
        df = raw.iloc[header_idx + 1:].copy()
        df.columns = [str(c).strip() for c in raw.iloc[header_idx]]
        date_col = date_col or next((c for c in df.columns if "日期" in c), None)
        amount_col = amount_col or next(
            (c for c in df.columns if any(k in c for k in ("贷方", "借方", "金额"))), None)
        if not date_col or not amount_col:
            continue
        text_cols = [c for c in df.columns if c not in (date_col, amount_col)]
        for _, row in df.iterrows():
            text = " ".join(str(row[c]) for c in text_cols)
            if keyword and keyword not in text:
                continue
            amount = pd.to_numeric(row[amount_col], errors="coerce")
            if pd.isna(amount) or amount == 0:
                continue
            date = pd.to_datetime(row[date_col], errors="coerce")
            records.append({
                "sheet": sheet_name,
                "date": date.strftime("%Y-%m-%d") if pd.notna(date) else str(row[date_col]),
                "amount": round(float(amount), 2),
                "summary": text[:120],
            })
    return records


def match(a, b):
    matched, rounding, suspected = [], [], []
    pool = list(b)
    rest_a = []
    for rec in a:
        hit = next((r for r in pool if r["date"] == rec["date"] and r["amount"] == rec["amount"]), None)
        if hit:
            pool.remove(hit)
            matched.append((rec, hit))
        else:
            rest_a.append(rec)
    rest_a2 = []
    for rec in rest_a:
        hit = next((r for r in pool if r["date"] == rec["date"] and abs(r["amount"] - rec["amount"]) <= 1), None)
        if hit:
            pool.remove(hit)
            rounding.append((rec, hit))
        else:
            rest_a2.append(rec)
    rest_a3 = []
    for rec in rest_a2:
        hit = next((r for r in pool if r["amount"] == rec["amount"]), None)
        if hit:
            pool.remove(hit)
            suspected.append((rec, hit))
        else:
            rest_a3.append(rec)
    return matched, rounding, suspected, rest_a3, pool


def rows(pairs, label_a, label_b, diff=False):
    out = []
    for ra, rb in pairs:
        row = {f"{label_a}_日期": ra["date"], f"{label_a}_金额": ra["amount"],
               f"{label_a}_摘要": ra["summary"], f"{label_b}_日期": rb["date"],
               f"{label_b}_金额": rb["amount"], f"{label_b}_摘要": rb["summary"]}
        if diff:
            row["差额"] = round(ra["amount"] - rb["amount"], 2)
        out.append(row)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("file_a")
    ap.add_argument("file_b")
    ap.add_argument("--keyword", default="")
    ap.add_argument("--sheet", default=None, help="worksheet name in file A")
    ap.add_argument("--date-a")
    ap.add_argument("--amount-a")
    ap.add_argument("--date-b")
    ap.add_argument("--amount-b")
    ap.add_argument("--out", default="对账差异.xlsx")
    args = ap.parse_args()

    a = load_records(args.file_a, args.keyword, args.sheet, args.date_a, args.amount_a)
    b = load_records(args.file_b, "", None, args.date_b, args.amount_b)
    if not a or not b:
        raise SystemExit(f"no records parsed: A={len(a)} B={len(b)}; check header/columns")
    matched, rounding, suspected, only_a, only_b = match(a, b)

    with pd.ExcelWriter(args.out) as w:
        pd.DataFrame(rows(matched, "公司侧", "客户侧")).to_excel(w, "匹配成功", index=False)
        pd.DataFrame(rows(rounding, "公司侧", "客户侧", diff=True)).to_excel(w, "尾差(≤1元)", index=False)
        pd.DataFrame(rows(suspected, "公司侧", "客户侧")).to_excel(w, "疑似对应", index=False)
        pd.DataFrame(only_a).to_excel(w, "仅公司侧有", index=False)
        pd.DataFrame(only_b).to_excel(w, "仅客户侧有", index=False)
    print(f"A记录 {len(a)} 笔, B记录 {len(b)} 笔")
    print(f"匹配 {len(matched)} | 尾差 {len(rounding)} | 疑似 {len(suspected)} | 仅A {len(only_a)} | 仅B {len(only_b)}")
    print(f"明细已写入: {Path(args.out).resolve()}")


if __name__ == "__main__":
    main()
