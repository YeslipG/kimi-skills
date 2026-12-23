# -*- coding: utf-8 -*-
"""OA 销售合同台账一键录入（Playwright + 本机 Edge 登录态）。

为什么用这个：把之前手工/逐条注入的 13 个字段、弹窗、日历全部写进一个脚本，
单次运行几十秒完成；附件用 Playwright set_input_files 直接塞，不走原生文件框。
不依赖 Kimi WebBridge。

准备：
  1. pip 的 playwright 已装（本机有），用 channel="msedge" 启动本机 Edge，
     使用默认用户配置目录（含 OA 登录态）。
  2. **运行前必须关闭所有 Edge 窗口**（Playwright 用持久化配置启动 Edge 需要独占该目录）。
  3. 若要保存：加 --save；否则停在填好未保存状态。

用法：
  python oa_sales_entry.py --pdf "C:\\path\\xxxx.pdf" --data "C:\\path\\data.json"
  python oa_sales_entry.py --pdf "..." --data "..." --save
  python oa_sales_entry.py --pdf "..." --data "..." --profile-dir "C:\\Users\\yesli\\AppData\\Local\\Microsoft\\Edge\\User Data"
  python oa_sales_entry.py --pdf "..." --data "..." --cdp "http://127.0.0.1:9222"

data.json 示例：
{
  "party_a": "吉林梅花氨基酸有限责任公司",
  "party_b": "北京国华技术有限公司",
  "unit": "北京国华技术有限公司",
  "year": "2026",
  "amount_wan": 0.04,
  "sign_date": "2026-10-28",
  "payment": "无",
  "province": "吉林省",
  "file_type": "复印件",
  "copies": "4",
  "summary": "吉林梅花直线轴承"
}

数据来源规则：金额(万元)=含税总额/10000；付款方式按合同，没写填“无”；
summary=甲方名称+合同商品摘要（如 吉林梅花直线轴承）；省份取甲方所在地。
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import time
from pathlib import Path

from playwright.sync_api import sync_playwright

PORTAL_URL = (
    "http://114.116.12.172:8899/wui/index.html#/main/portal/portal-10-15"
    "?menuIds=0,10&menuPathIds=0,10"
)
LIST_URL = (
    "http://114.116.12.172:8899/wui/index.html#/main/cube/search"
    "?customid=72&menuIds=-2,-38&menuPathIds=-2,-46,-38"
)
DEFAULT_PROFILE_SOURCE = r"C:\Users\yesli\AppData\Local\Microsoft\Edge\User Data"
DEFAULT_PROFILE_COPY = r"C:\Users\yesli\AppData\Local\Temp\edge-oa-profile"
MIN_PROFILE_FILES = [
    "Local State",
    r"Default\Preferences",
    r"Default\Secure Preferences",
    r"Default\Login Data",
    r"Default\Network\Cookies",
    r"Default\Network\Cookies-journal",
    r"Default\Network\TransportSecurity",
]
MIN_PROFILE_DIRS = [r"Default\Local Storage", r"Default\Session Storage"]


def prepare_profile_copy(source: str, dest: str) -> str:
    """把用户 Edge 里和登录态/会话有关的最小文件复制到非默认目录。

    新版 Edge 禁止在默认 user-data-dir 上开远程调试，所以要用一份副本目录；
    Cookie 用 Windows 用户 DPAPI 加密，同一用户、同一台机器可以解出来。
    """
    import shutil

    src = Path(source)
    dst = Path(dest)
    if not (src / "Default" / "Network" / "Cookies").exists():
        raise FileNotFoundError(f"找不到 Edge Cookie: {src}")
    if dst.exists():
        shutil.rmtree(dst, ignore_errors=True)
    dst.mkdir(parents=True, exist_ok=True)
    for rel in MIN_PROFILE_FILES:
        s = src / rel
        if s.exists():
            t = dst / rel
            t.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(s, t)
    for rel in MIN_PROFILE_DIRS:
        s = src / rel
        if s.exists():
            t = dst / rel
            shutil.copytree(s, t, dirs_exist_ok=True)
    return str(dst)


def log(msg: str) -> None:
    print(msg, flush=True)


def wait_value(page, field_id: str, timeout: int = 15000):
    page.wait_for_function(
        "(id) => { const e = document.getElementById(id); return e && e.value && e.value.length > 0; }",
        arg=field_id,
        timeout=timeout,
    )


def eval_ok(page, js: str, arg=None):
    return page.evaluate(js, arg)


def wait_modal(page, title_text: str, timeout: int = 12000):
    page.wait_for_function(
        "(t) => [...document.querySelectorAll('.ant-modal')].some(m => m.offsetParent && m.innerText.includes(t))",
        arg=title_text,
        timeout=timeout,
    )


def select_ant_option(page, container_id: str, option_text: str):
    """点开 ant-select 下拉并选精确文本项，等待 hidden input 有值。"""
    page.evaluate(
        """(id) => { const c = document.querySelector('#' + id); const s = c && c.querySelector('.ant-select'); if (s) s.click(); }""",
        container_id,
    )
    page.wait_for_function(
        """() => [...document.querySelectorAll('.ant-select-dropdown li')].some(li => li.getClientRects().length)""",
        timeout=8000,
    )
    ok = page.evaluate(
        """(t) => { const opts = [...document.querySelectorAll('.ant-select-dropdown li')].filter(li => li.getClientRects().length); const hit = opts.find(li => li.textContent.trim() === t); if (!hit) return [...opts.map(li=>li.textContent.trim())].slice(0,20); hit.click(); return true; }""",
        option_text,
    )
    if ok is not True:
        raise RuntimeError(f"下拉 {container_id} 找不到选项 {option_text}，现有: {ok}")
    page.wait_for_timeout(500)
    page.wait_for_function(
        "(id) => { const e = document.getElementById(id); return e && e.value !== ''; }",
        arg=container_id.replace("selectfield", "field"),
        timeout=8000,
    )


def select_contract_type(page):
    page.evaluate(
        """() => { const td = [...document.querySelectorAll('td')].find(t => (t.innerText||'').trim() === '合同类型'); if (!td || !td.nextElementSibling) return false; const b = td.nextElementSibling.querySelector('button'); if (b) b.click(); return true; }"""
    )
    wait_modal(page, "合同类型")
    page.wait_for_timeout(400)
    ok = page.evaluate(
        """() => { const m = [...document.querySelectorAll('.ant-modal')].find(x => x.offsetParent && x.innerText.includes('合同类型')); if (!m) return false; const c = [...m.querySelectorAll('td')].find(td => td.innerText.trim() === '销售合同'); if (!c) return false; c.click(); c.dispatchEvent(new MouseEvent('dblclick', {bubbles:true, detail:2})); return true; }"""
    )
    if not ok:
        raise RuntimeError("合同类型弹窗里没找到“销售合同”")
    page.wait_for_function(
        """() => { const e = document.getElementById('field8501'); const m = [...document.querySelectorAll('.ant-modal')].some(x => x.offsetParent && x.innerText.includes('合同类型')); return e && e.value !== '' && !m; }""",
        timeout=10000,
    )


def select_party(page, span_id: str, field_id: str, name: str):
    page.evaluate(
        """(sid) => { const s = document.getElementById(sid); if (!s) return false; const b = s.parentElement.querySelector('.ant-input-group-wrap button'); if (b) b.click(); return !!b; }""",
        span_id,
    )
    wait_modal(page, "客户")
    page.wait_for_timeout(500)
    page.evaluate(
        """() => { const m = [...document.querySelectorAll('.ant-modal')].find(x => x.offsetParent && x.innerText.includes('客户')); const adv = [...m.querySelectorAll('button,a')].find(b => (b.innerText||'').replace(/\\s+/g,'') === '高级搜索'); if (adv) adv.click(); }"""
    )
    page.wait_for_function(
        """() => { const m = [...document.querySelectorAll('.ant-modal')].find(x => x.offsetParent && x.innerText.includes('客户')); return !!(m && m.querySelector('#name')); }""",
        timeout=8000,
    )
    page.evaluate(
        """(name) => { const m = [...document.querySelectorAll('.ant-modal')].find(x => x.offsetParent && x.innerText.includes('客户')); const i = m.querySelector('#name'); const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set; set.call(i, name); i.dispatchEvent(new Event('input', {bubbles:true})); i.dispatchEvent(new Event('change', {bubbles:true})); }""",
        name,
    )
    page.wait_for_timeout(250)
    page.evaluate(
        """() => { const m = [...document.querySelectorAll('.ant-modal')].find(x => x.offsetParent && x.innerText.includes('客户')); const b = [...m.querySelectorAll('button')].find(x => (x.innerText||'').replace(/\\s+/g,'') === '搜索'); if (b) b.click(); }"""
    )
    page.wait_for_function(
        """(name) => { const m = [...document.querySelectorAll('.ant-modal')].find(x => x.offsetParent && x.innerText.includes('客户')); return !!(m && [...m.querySelectorAll('td')].some(td => td.innerText.trim() === name)); }""",
        arg=name,
        timeout=15000,
    )
    page.evaluate(
        """(name) => { const m = [...document.querySelectorAll('.ant-modal')].find(x => x.offsetParent && x.innerText.includes('客户')); const c = [...m.querySelectorAll('td')].find(td => td.innerText.trim() === name); c.click(); c.dispatchEvent(new MouseEvent('dblclick', {bubbles:true, detail:2})); }""",
        name,
    )
    page.wait_for_function(
        """(id) => { const e = document.getElementById(id); const m = [...document.querySelectorAll('.ant-modal')].some(x => x.offsetParent && x.innerText.includes('客户')); return e && e.value !== '' && !m; }""",
        arg=field_id,
        timeout=10000,
    )


def select_date(page, date_str: str):
    y_, m_, d_ = (int(x) for x in date_str.split("-"))
    titles = [f"{y_}-{m_}-{d_}", f"{y_}-{m_:02d}-{d_:02d}"]
    page.evaluate(
        """() => { const i = document.querySelector('#datefield7070 .picker-icon'); if (i) i.click(); }"""
    )
    page.wait_for_function(
        """() => [...document.querySelectorAll('.ant-calendar')].some(c => c.getClientRects().length)""",
        timeout=8000,
    )
    for _ in range(30):
        state = page.evaluate(
            """([titles, date]) => {
                const cal = [...document.querySelectorAll('.ant-calendar')].find(c => c.getClientRects().length);
                if (!cal) return 'no-cal';
                let cell = null;
                for (const t of titles) { cell = cal.querySelector('td[title="' + t + '"]'); if (cell) break; }
                if (cell) { cell.click(); return 'clicked'; }
                const y = parseInt((cal.querySelector('.ant-calendar-year-select')?.textContent || '2026').replace(/\\D/g,''), 10);
                const m = parseInt((cal.querySelector('.ant-calendar-month-select')?.textContent || '1').replace(/\\D/g,''), 10);
                const [ty, tm] = date.split('-').map(Number);
                const diff = (y - ty) * 12 + (m - tm);
                const btn = cal.querySelector(diff >= 0 ? '.ant-calendar-prev-month-btn' : '.ant-calendar-next-month-btn');
                if (!btn) return 'no-btn';
                btn.click();
                return 'nav';
            }""",
            [titles, date_str],
        )
        if state == "clicked":
            break
        if state in ("no-cal", "no-btn"):
            raise RuntimeError(f"日历操作失败: {state}")
        page.wait_for_timeout(150)
    else:
        raise RuntimeError("日历翻页超过次数仍未找到目标日期")
    page.wait_for_function(
        """() => { const e = document.getElementById('field7070'); return e && e.value && e.value !== ''; }""",
        timeout=6000,
    )


def fill_field(page, field_id: str, value: str):
    """先试 Playwright fill（真实输入），若被 OA 清空则退回原生 setter；最后回读。"""
    loc = page.locator(f"#{field_id}")
    loc.click()
    loc.fill(value)
    page.wait_for_timeout(150)
    got = page.evaluate("(id) => (document.getElementById(id) || {}).value || ''", field_id)
    if got != value:
        page.evaluate(
            """([id, v]) => { const el = document.getElementById(id); if (!el) return; const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype; Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, v); el.dispatchEvent(new Event('input', {bubbles:true})); el.dispatchEvent(new Event('change', {bubbles:true})); el.dispatchEvent(new Event('blur', {bubbles:true})); }""",
            [field_id, value],
        )
        page.wait_for_timeout(150)
        got = page.evaluate("(id) => (document.getElementById(id) || {}).value || ''", field_id)
    if got != value:
        raise RuntimeError(f"字段 {field_id} 写入失败：期望 {value!r}，实际 {got!r}")
    # blur 一下让联动/校验刷新
    page.evaluate(
        """(id) => { const e = document.getElementById(id); if (e) { e.dispatchEvent(new Event('blur', {bubbles:true})); e.blur && e.blur(); } }""",
        field_id,
    )


def upload_pdf(page, pdf: Path):
    # 优先直接给 input[type=file] 塞文件（不弹原生框）
    try:
        page.locator("input[type=file]").first.set_input_files(str(pdf))
    except Exception:
        with page.expect_file_chooser(timeout=8000) as fc:
            page.evaluate(
                """() => { const b = [...document.querySelectorAll('button')].find(b => (b.innerText||'').includes('上传附件') && b.getClientRects().length); if (b) b.click(); }"""
            )
        fc.value.set_files(str(pdf))
    page.wait_for_function(
        """() => { const e = document.getElementById('field7071'); return e && e.value && e.value.length > 0; }""",
        timeout=30000,
    )
    page.wait_for_timeout(800)
    attach_text = page.evaluate(
        """() => { const e = document.getElementById('field7071'); const c = e && e.closest('[id^=container_field7071], .wf-form-upload, td'); return (c ? c.innerText : '').replace(/\\s+/g, ' ').trim(); }"""
    )
    if pdf.name not in attach_text:
        # 有的布局把附件名放在兄弟节点，退一步在页面里找
        body_has = page.evaluate("(n) => (document.body.innerText || '').includes(n)", pdf.name)
        if not body_has:
            raise RuntimeError("附件上传后页面没有出现文件名，请检查")
    return True


def read_values(page) -> dict:
    ids = [
        "field7048", "field8615", "field8501", "field7155", "field7156",
        "field8172", "field7069", "field7070", "field7072", "field7077",
        "field7081", "field7085", "field7084", "field7086", "field7071",
    ]
    return page.evaluate(
        """(ids) => { const o = {}; for (const id of ids) { const e = document.getElementById(id); o[id] = e ? (e.value || '') : null; } return o; }""",
        ids,
    )


def click_save_and_new(page):
    clicked = page.evaluate(
        """() => { const b = [...document.querySelectorAll('button')].find(x => x.getClientRects().length && (x.innerText || '').replace(/\\s+/g, '') === '保存并新建'); if (!b) return false; b.click(); return true; }"""
    )
    if not clicked:
        raise RuntimeError("找不到“保存并新建”按钮")
    # 保存成功：附件/金额等字段清空 或 URL 带上 guid=card（新建页）
    deadline = time.time() + 25
    while time.time() < deadline:
        page.wait_for_timeout(500)
        blank = page.evaluate(
            """() => { const a = document.getElementById('field7071'); const b = document.getElementById('field8172'); return !a || (!a.value && !b.value); }"""
        )
        if blank:
            page.wait_for_timeout(800)
            return True
    raise RuntimeError("点了保存并新建后表单未清空，可能保存失败或有校验提示；请人工检查页面")


def find_new_record(list_page, data: dict) -> dict:
    list_page.reload()
    list_page.wait_for_timeout(2500)
    amount_str = str(data["amount_wan"]).rstrip("0").rstrip(".")
    result = list_page.evaluate(
        """([partyA, summary, amount, date]) => {
            const rows = [...document.querySelectorAll('table tr')].map(tr => (tr.innerText || '').replace(/\\s+/g, ' ').trim()).filter(t => t.length > 20);
            const cand = rows.filter(t => t.includes(partyA) && t.includes(summary) && t.includes(amount));
            return {total: rows.length, cand};
        }""",
        [data["party_a"], data.get("summary", ""), amount_str, data.get("sign_date", "")],
    )
    cands = result.get("cand", [])
    if not cands:
        raise RuntimeError(f"台账里没找到新记录（返回 {result}）")
    row = cands[0]
    m = re.search(r"(BGJ|GHG)-\d{4}-\d{2}-\d{3}", row)
    if not m:
        raise RuntimeError(f"找到疑似记录但没解析出合同编号: {row}")
    return {"contract_no": m.group(0), "row": row, "total": result.get("total")}


def main() -> int:
    ap = argparse.ArgumentParser(description="OA 销售合同台账一键录入")
    ap.add_argument("--pdf", required=True, help="合同附件 PDF 绝对路径")
    ap.add_argument("--data", required=True, help="字段 JSON 文件路径")
    ap.add_argument("--save", action="store_true", help="填完后直接点“保存并新建”并回台账取合同编号、给 PDF 改名")
    ap.add_argument("--profile-dir", default="", help="直接使用的 Edge 用户数据目录副本（不传则自动从 --profile-source 复制一份最小配置）")
    ap.add_argument("--profile-source", default=DEFAULT_PROFILE_SOURCE, help="本机 Edge 用户数据目录（默认配置目录）")
    ap.add_argument("--cdp", default="", help="已有开启远程调试的 Edge 地址，如 http://127.0.0.1:9222")
    ap.add_argument("--portal-url", default=PORTAL_URL)
    args = ap.parse_args()

    pdf = Path(args.pdf).resolve()
    if not pdf.exists():
        print(f"错误：PDF 不存在 {pdf}")
        return 2
    data = json.loads(Path(args.data).read_text(encoding="utf-8-sig"))
    for k in ("party_a",):
        if not data.get(k):
            print(f"错误：data.json 缺少 {k}")
            return 2
    data.setdefault("unit", "北京国华技术有限公司")
    data.setdefault("party_b", "北京国华技术有限公司")
    data.setdefault("year", str(data.get("sign_date", ""))[:4] or "2026")
    data.setdefault("file_type", "复印件")
    data.setdefault("copies", "4")
    data.setdefault("payment", "无")

    with sync_playwright() as p:
        browser = None
        context = None
        via_cdp = bool(args.cdp)
        if args.cdp:
            log(f"连接已开启调试的 Edge: {args.cdp}")
            browser = p.chromium.connect_over_cdp(args.cdp)
            context = browser.contexts[0]
        else:
            if args.profile_dir:
                prof_dir = args.profile_dir
                log(f"使用指定的 Edge 配置副本: {prof_dir}")
            else:
                log(f"从 {args.profile_source} 复制最小登录态配置到 {DEFAULT_PROFILE_COPY} …")
                try:
                    prof_dir = prepare_profile_copy(args.profile_source, DEFAULT_PROFILE_COPY)
                except Exception as exc:
                    print(f"复制 Edge 配置失败: {exc}\n请确认 Edge 已退出，或手动传 --profile-dir。")
                    return 3
            log(f"启动 Edge（配置目录副本: {prof_dir}）…")
            try:
                context = p.chromium.launch_persistent_context(
                    user_data_dir=prof_dir,
                    channel="msedge",
                    headless=False,
                    viewport=None,
                    args=["--start-maximized", "--disable-features=msEdgeSidebarV2"],
                )
            except Exception as exc:
                print(
                    "启动 Edge 失败：请确认已关闭所有 Edge 窗口（登录态已复制，不受影响）。\n"
                    f"原始错误: {exc}"
                )
                return 3

        try:
            pages = context.pages
            page = pages[0] if pages else context.new_page()

            # 1) 门户首页 → 点“销售合同台账”快捷入口（新标签打开列表）
            log("打开 OA 门户首页并点“销售合同台账”…")
            page.goto(args.portal_url, wait_until="domcontentloaded", timeout=45000)
            page.wait_for_timeout(2500)
            try:
                with context.expect_page(timeout=12000) as pi:
                    page.evaluate(
                        """() => { const card = [...document.querySelectorAll('div[title]')].find(e => e.getAttribute('title') === '销售合同台账' && e.querySelector('.quickentry-title1')); const el = card || [...document.querySelectorAll('div.quickentry-title1')].find(e => e.textContent.trim() === '销售合同台账'); if (el) (el.closest('div[title]') || el.parentElement).click(); }"""
                    )
                list_page = pi.value
            except Exception:
                log("快捷入口未打开新标签，直接打开销售合同台账列表 URL")
                list_page = context.new_page()
                list_page.goto(LIST_URL, wait_until="domcontentloaded", timeout=45000)
            list_page.wait_for_load_state("domcontentloaded")
            list_page.wait_for_timeout(3000)
            if "customid=72" not in list_page.url:
                list_page.goto(LIST_URL, wait_until="domcontentloaded", timeout=45000)
                list_page.wait_for_timeout(3000)

            # 2) 列表 → 右上角“新 建”（新标签打开合同台账表单）
            log("点“新 建”…")
            try:
                new_btn = list_page.locator("button", has_text=re.compile(r"新\s*建")).first
                new_btn.wait_for(state="visible", timeout=20000)
                with context.expect_page(timeout=20000) as pi2:
                    new_btn.click()
                form = pi2.value
            except Exception as exc:
                raise RuntimeError(f"点“新建”后没有打开表单页: {exc}")
            form.wait_for_load_state("domcontentloaded")
            form.wait_for_timeout(1500)
            form.wait_for_selector("input[type=file]", timeout=30000)
            if "formId=-95" not in form.url and "card?type=1" not in form.url:
                raise RuntimeError(f"表单页 URL 异常: {form.url}")
            log(f"表单页: {form.url}")

            # 3) 按顺序填：附件 → 合同类型 → 合同单位 → 合同年份 → 甲方 → 金额 → 日期 → 付款 → 省份 → 文件类型 → 份数 → 说明
            log("上传附件…")
            upload_pdf(form, pdf)
            log("选择合同类型=销售合同…")
            select_contract_type(form)
            log("选择合同单位…")
            select_ant_option(form, "selectfield7048", data["unit"])
            log("选择合同年份…")
            select_ant_option(form, "selectfield8615", data["year"])
            log("选择甲方…")
            select_party(form, "field7155span", "field7155", data["party_a"])
            # 乙方：合同单位选完后通常自动带出；没带出再选
            if not form.evaluate("() => (document.getElementById('field7156')||{}).value || ''"):
                log("选择乙方…")
                select_party(form, "field7156span", "field7156", data["party_b"])
            log("填金额(万元)…")
            fill_field(form, "field8172", str(data["amount_wan"]))
            log("选签订日期…")
            select_date(form, data["sign_date"])
            log("填付款方式/省份/份数/合同说明…")
            fill_field(form, "field7072", data["payment"])
            fill_field(form, "field7081", data["province"])
            fill_field(form, "field7084", str(data["copies"]))
            fill_field(form, "field7086", data["summary"])
            if not form.evaluate("() => (document.getElementById('field7085')||{}).value || ''"):
                log("选择文件类型…")
                select_ant_option(form, "selectfield7085", data["file_type"])

            vals = read_values(form)
            log("已填字段值：" + json.dumps(vals, ensure_ascii=False))

            if not args.save:
                log("已填好，未点保存（加 --save 才会保存）。")
                return 0

            log("点“保存并新建”…")
            click_save_and_new(form)
            log("保存成功，回台账查新记录与合同编号…")
            rec = find_new_record(list_page, data)
            log(f"新记录合同编号: {rec['contract_no']} | 行: {rec['row']}")
            new_name = pdf.stem + "-" + rec["contract_no"] + pdf.suffix
            target = pdf.with_name(new_name)
            if target.exists():
                log(f"目标文件已存在，不覆盖: {target}")
                return 1
            pdf.rename(target)
            log(f"合同文件已改名为: {target}")
            print(json.dumps({"saved": True, "contract_no": rec["contract_no"], "pdf": str(target), "row": rec["row"]}, ensure_ascii=False))
            return 0
        finally:
            if via_cdp:
                pass  # 不要关闭用户已开的浏览器，只断开连接
            elif browser is not None:
                try:
                    browser.close()
                except Exception:
                    pass
            elif context is not None:
                try:
                    context.close()
                except Exception:
                    pass


if __name__ == "__main__":
    sys.exit(main())
