---
name: yeslip-oa-oa-travel-expense-entry
description: 从差旅费报销单文件（.docx / .xlsx / 图片）提取行程与费用，通过 OpenCode Browse（首选；Kimi WebBridge 备用）自动填写泛微 E-cology OA 的《差旅费报销单》网页表单（workflow/req 创建页，如 workflowid=156）。当用户给出差旅费报销文件和 OA 表单网址要求"填到网页上/OA里/录入报销单"时使用；也适用于"把这个报销单填到 114.116.12.172 这类泛微流程表单"的场景。填写前必须和用户对账（小计、合计、归属不明的费用），提交按钮永远由用户确认后才点。
---

# OA 差旅费报销单自动填表

把差旅费报销文件的数据填进泛微 E-cology 网页表单。三个阶段：**取数 → 对账 → 填表**。

## 第 0 步：准备浏览器（首选 OpenCode Browse，Kimi WebBridge 备用）

**开始任何工作之前，先确认 OpenCode Browse 可用**（本机 Edge 扩展已安装并配对）：

```powershell
python C:\Users\yesli\.agents\skills\yeslip-oa-oa-travel-expense-entry\scripts\browse_ready.py
```

- 退出码 0（`browse ready: Relay running, extension connected, browser = Edge ...`）才能继续；脚本会在 relay 未运行时自动后台拉起，并核对 Edge 扩展已连接。
- 若失败：先看 `browse status`，确认用户 Edge 已打开且 browse 扩展已启用/配对；不要改去内置浏览器，除非用户明确指定。只有确认 OpenCode Browse 不可用或实际步骤失败时，才启用下面的 Kimi WebBridge 备用方案。
- **备用方案：Kimi WebBridge**：调用 Skill 工具加载 `kimi-webbridge`，运行 `~/.kimi-webbridge/bin/kimi-webbridge status`，需 `running:true` 且 `extension_connected:true`；否则按 kimi-webbridge skill 里的 `references/operations.md` 处理。实测 status 报 "PID file exists but HTTP probe failed" 是守护进程卡死，`~/.kimi-webbridge/bin/kimi-webbridge restart` 即可恢复；重启后等 5 秒再查 status，不要急着让用户开浏览器。回退原因记入最终汇报。

## 前置条件

- 用户已给出：① 报销单文件（docx/xlsx/图片）② OA 表单网址
- OpenCode Browse 已就绪（或备用 kimi-webbridge 健康检查通过，见第 0 步）

## 阶段一：提取报销数据

按文件类型提取**行程明细**（出发时间、车种、车次、起点、到达时间、终点、车船费）
和**其他费用**（补助、市内交通费、旅馆费、其他），以及出差人、部门、出差事由、日期区间：

- **docx**：`python-docx` 遍历 `doc.tables` 的所有行列；金额列常带合并单元格，注意去重
- **xlsx**：openpyxl 读单元格
- **图片**：直接读图识别（手写字迹注意数字校验）

提取后**立刻验算**：各行车船费之和 + 其他费用之和 = 总计。
若用户另给了目标合计（如"结果应该是 6172.89"），反推差额并定位差异在哪一笔——
差额不在文件里时（如退票费、附加费），明确问用户这笔钱的金额和归属，不要猜。

## 阶段二：和用户对账（关键，不要跳过）

填表前向用户确认三件事：

1. **金额对账**：车费小计、补助小计（含途中补助、住宿节约补助公式取整项）、旅馆费小计、其他费用小计、总合计、大写金额
2. **归属不明的费用**：文件里对不上的差额（如退票费 163.38 或住宿节约补助）记到哪一行哪一列
3. **主表与附件确认**：
   - **财务会计审核（`field7871`，必填）**：默认办理人为 **`程雯雯`**（`id="58"`，唐山国华科技国际工程有限公司财务部；**注意姓「程」非「陈」**，口头常误作「陈雯雯」），对账时向用户确认是否沿用默认人选或改选其他人
   - **附件上传（`field8636`）**：确认是否把原始报销单图片/文件同步上传到表单附件栏

## 阶段三：网页填表

字段映射和页面行为细节见 [references/workflow-156-fields.md](references/workflow-156-fields.md)，
核心流程（以本机 OpenCode Browse + Edge 为准；`oa-travel-expense` 是本任务命名标签）：

1. **定位/打开页面**：先 `browse tabs --group "OA差旅报销"` 查看本任务标签。没有 `oa-travel-expense` 时就新开后台标签（共享用户 Edge 登录态）：
   ```powershell
   browse tabs new --id oa-travel-expense --group "OA差旅报销" --url "<报销单网址>" --keepOpen
   ```
   已有标签时用 `browse navigate --tab oa-travel-expense --url "<报销单网址>"` 打开/刷新，等 ~4s 加载。若用户已在 Edge 打开该页面且希望复用原标签，请用户点击该标签上的 browse 扩展按钮把标签借给代理（`browse tabs` 会列出 lent tab）；不要操作用户未借出的标签。
2. **探测字段**：用 `python scripts/browse_eval.py oa-travel-expense <js文件>` 执行 JS（内部等价 `browse eval --tab oa-travel-expense --world main --timeout 120000 --expression ...`；**必须 `--world main`** 才能访问 `window.WfForm` 等页面全局变量）。枚举 `input[id^=field]` 并取相邻 td 文本得到标签映射；
   明细表列有二级表头（标准/金额）易错位，**用 `browse screenshot --tab oa-travel-expense --fullPage --path "C:\Users\yesli\Desktop\差旅报销单_预览.png"` 截图肉眼核对**。
3. **填值**：页面有 `window.WfForm` API，一律用 `scripts/browse_eval.py` 在页面主世界调
   `WfForm.changeFieldValue("fieldXXXX_i",{value:"..."})` 填；明细行不够用 `WfForm.addDetailRow("detail_1",{})` 加行。
   - **财务会计审核（`field7871`）**：默认选 **`程雯雯`**（`id="58"`）。可用 `WfForm.changeFieldValue("field7871", {value:"58", specialobj:[{id:"58", name:"程雯雯"}]})`，或 `browse click` 点击放大镜弹出 HR 单选框后点选「程雯雯」行；务必验证 `WfForm.getFieldValue("field7871")` 非空且 `WfForm.getBrowserShowName("field7871") === "程雯雯"`（红星 `*` 必须消失）
   - 每填一批用 `WfForm.getFieldValue` 读回验证
4. **上传附件（`field8636`）**：
   - 若原始报销单为横拍/倒置照片，上传前先用 Pillow **旋正方向**并另存为清晰中文文件名（如 `差旅费报销单-<姓名>-<发起日期>.jpg`）
   - 优先定位所在 `tr` 文本含「附件上传」的 `input[type="file"]`（避开签字意见等其他隐藏 file input），用 `browse eval` 取得该 input 的 id/选择器。
   - 用 Browse 上传：`browse upload --tab oa-travel-expense --selector "#<input id>" --files "<本地文件绝对路径>"`。Browse 会自动触发真实 input/change 事件，不需要扩展「允许访问文件 URL」；文件必须位于 Browse 文件根目录（桌面、下载、文档、`D:\DaliyWork`、`D:\YeslipW`，不在其中先复制到桌面或对应根目录）。
   - 仅当 Browse 不可用/失败回退 Kimi WebBridge 时，才用本 skill 的 `scripts/webbridge_upload_dt.py` 通过页面 `DataTransfer` + `change` 事件触发 Plupload 上传（Kimi 的 `upload` 需要 Edge 扩展开启「允许访问文件 URL」）：`python scripts/webbridge_upload_dt.py <session> <本地文件路径> [tabId] [上传文件名]`
   - 验证 `WfForm.getFieldValue("field8636")` 返回非空服务器文档 ID，且附件行显示蓝字文件名与文件大小；完成后清理临时文件
5. **截图核对**：用 `browse screenshot --tab oa-travel-expense --fullPage --path "C:\Users\yesli\Desktop\差旅报销单_<姓名>_<发起日期>.png"` 保存全页截图，再用图片读取工具给用户确认

### 必踩的坑

- **中文乱码/引号损坏**：Browse 模式用本 skill 的 `scripts/browse_eval.py`（Python 参数列表传参，UTF-8）执行所有含中文/引号的 JS；不要直接在 PowerShell/cmd 里拼带引号的 `browse eval`。Kimi WebBridge 备用时用 `scripts/webbridge_eval.py`（ASCII 转义）代替 `curl -d`。
- **select 下拉**：两次 eval 调用之间下拉会自动关闭（Browse 与 Kimi WebBridge 同理），「开下拉+点选项」必须在同一次 eval 内完成。
  更稳的做法：直接用 `changeFieldValue` 设选项 id（"0","1",…），再用 `getSelectShowName` 验证
- **日期控件是纯日期**：`YYYY-MM-DD HH:mm` 会被拒（字段变空），只能填 `YYYY-MM-DD`，时刻信息进不了表单
- **财务会计审核同音错字**：默认办理人真实姓名为 **`程雯雯`**（`id="58"`），**不是「陈雯雯」**。若在联想输入框直接手打「陈雯雯」，联想列表无匹配项，页面虽残留文字但红星 `*` 不消、后台 `field7871` 实为空，提交会被拦。必须通过 `WfForm` 写入 `id="58"` 或打开放大镜弹窗点选「程雯雯」并校验 `getFieldValue("field7871")` 非空
- **附件上传**：Browse 优先用 `browse upload --tab oa-travel-expense --selector "#<input id>" --files "<绝对路径>"`（文件根目录：桌面、下载、文档、`D:\DaliyWork`、`D:\YeslipW`），会自动触发真实 change 事件且无需扩展开关。若回退 Kimi WebBridge，其 `upload` 需要 Edge 扩展开启「允许访问文件 URL」，默认关闭会报 `extension_error`，改用 `scripts/webbridge_upload_dt.py` 经 `DataTransfer` 注入目标 `input[type="file"]` 并触发 `change` 事件；无论哪种方式务必校验 `WfForm.getFieldValue("field8636")` 拿到附件文档 ID
- **标题 requestname 写不进**：`changeFieldValue("requestname",…)` 不生效——表单会按
  「差旅费报销单-姓名-发起日期」自动生成标题。不要尝试手改，用自动标题即可

### 提交纪律

- 「金额合计」「金额合计大写」是联动字段，自动算，**不要手写**；大写字段读出来是数字但页面显示中文大写，属正常
- 填完后：截图 → 告诉用户金额、已选审核人、已传附件与空缺项 → **等用户明确说提交再点「提 交」**
- 收尾前确认用户已保存/提交；Browse 模式用 `browse tabs close --tab oa-travel-expense` 关闭本任务自建标签（借自用户的标签会自动归还，不会关闭）；需要让用户接着看时保留标签不要关即可


## 备用方案：Kimi WebBridge（仅 OpenCode Browse 不可用或失败时）

1. 调用 Skill 工具加载 `kimi-webbridge`，检查 `~/.kimi-webbridge/bin/kimi-webbridge status`（需 `running:true` 且 `extension_connected:true`）；异常按 kimi-webbridge skill 处理。
2. 原 WebBridge 流程：`list_browser_tabs`/`attach_tab` 借用已有标签；`navigate` 新开标签（`newTab:true`、`group_title:"OA差旅报销"`、`session:"oa"`）；`evaluate` 执行 JS（含中文用 `python scripts/webbridge_eval.py oa <js文件>`）；附件上传失败可用 `python scripts/webbridge_upload_dt.py oa <文件> [tabId]`；截图用 `bash "C:/Users/yesli/.agents/Skills/kimi-webbridge/scripts/screenshot.sh" -s oa`；结束 `close_session` 前用 `mark_tab(keep:"handoff")` 保留用户借用的标签。
3. 所有业务核验（字段读回、`WfForm.getFieldValue("field8636")`、对账、提交前等用户确认）保持不变；在最终汇报中注明“使用 Kimi WebBridge 备用方案”。

## 参考数据格式（行程明细行）

```
["2026-06-10","高铁二等座","G98","唐山","2026-06-10","上海虹桥","671.00","163.38(其他列,可选)"]
```
