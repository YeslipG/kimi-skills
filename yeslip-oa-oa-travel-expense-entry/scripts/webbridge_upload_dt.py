#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
webbridge_upload_dt.py — 通过 kimi-webbridge 的 evaluate + DataTransfer 上传本地文件到泛微 OA 附件栏（field8636）。

为什么需要它：Edge 扩展默认关闭“允许访问文件 URL”，直接调 kimi-webbridge 的 upload 会报
extension_error。本脚本把本地文件编码为 Base64，在页面内构造 File + DataTransfer 注入到
“附件上传”对应的 Plupload <input type="file"> 并派发 change 事件，无需扩展文件权限且中文安全。

用法：
  python webbridge_upload_dt.py <session> <本地文件路径> [tabId] [上传文件名]

示例：
  python webbridge_upload_dt.py oa-travel-expense "C:\\temp\\差旅费报销单-姚劲-2026-12-10.jpg" 842234217
"""
import base64
import json
import mimetypes
import os
import sys
import urllib.request


def upload_via_datatransfer(session, local_path, tab_id=None, upload_name=None, field_id="field8636"):
    if not os.path.isfile(local_path):
        print(f"ERROR: file not found: {local_path}", file=sys.stderr)
        sys.exit(1)

    filename = upload_name or os.path.basename(local_path)
    mime, _ = mimetypes.guess_type(filename)
    if not mime:
        mime = "application/octet-stream"

    with open(local_path, "rb") as f:
        b64 = base64.b64encode(f.read()).decode("ascii")

    # Safely serialize parameters into JS as pure ASCII JSON literals
    js_filename = json.dumps(filename, ensure_ascii=True)
    js_mime = json.dumps(mime, ensure_ascii=True)
    js_field = json.dumps(field_id, ensure_ascii=True)

    code = f"""(async () => {{
  const wf = window.WfForm;
  const fieldId = {js_field};
  const beforeVal = wf ? String(wf.getFieldValue(fieldId) || '') : '';
  const inputs = Array.from(document.querySelectorAll('input[type="file"]'));
  const target = inputs.find(el => {{
    const tr = el.closest('tr');
    return tr && /附件上传/.test(tr.innerText || '');
  }}) || inputs[0];

  if (!target) {{
    return JSON.stringify({{ ok: false, error: 'No input[type=file] found on page' }});
  }}

  const bin = atob("{b64}");
  const arr = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
  const file = new File([arr], {js_filename}, {{ type: {js_mime} }});
  const dt = new DataTransfer();
  dt.items.add(file);
  target.files = dt.files;
  target.dispatchEvent(new Event('change', {{ bubbles: true }}));

  let afterVal = beforeVal;
  for (let k = 0; k < 24; k++) {{
    await new Promise(r => setTimeout(r, 500));
    afterVal = wf ? String(wf.getFieldValue(fieldId) || '') : '';
    if (afterVal && afterVal !== beforeVal) break;
  }}

  const tr = target.closest('tr');
  const rowText = tr ? tr.innerText.trim().replace(/\\s+/g, ' ') : '';
  return JSON.stringify({{
    ok: !!(afterVal && afterVal !== beforeVal),
    inputId: target.id,
    filename: {js_filename},
    mime: {js_mime},
    beforeVal,
    afterVal,
    rowText
  }});
}})()"""

    args = {"code": code}
    if tab_id is not None:
        args["tabId"] = int(tab_id)

    payload = {"action": "evaluate", "args": args, "session": session}
    data = json.dumps(payload, ensure_ascii=True).encode("ascii")
    req = urllib.request.Request(
        "http://127.0.0.1:10086/command",
        data=data,
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=120) as r:
        resp = json.loads(r.read().decode("utf-8"))

    if not resp.get("ok"):
        print("ERROR:", json.dumps(resp, ensure_ascii=False)[:800], file=sys.stderr)
        sys.exit(1)

    val = resp["data"].get("value")
    try:
        parsed = json.loads(val)
        print(json.dumps(parsed, ensure_ascii=False, indent=2))
        if not parsed.get("ok"):
            sys.exit(1)
    except (TypeError, json.JSONDecodeError):
        print(val)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(2)
    sess = sys.argv[1]
    path = sys.argv[2]
    tid = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else None
    uname = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] else None
    upload_via_datatransfer(sess, path, tid, uname)
