---
name: yeslip-oa-oainputskill
description: |
  在 Edge 中把销售采购合同图片或 PDF 批量录入国华科技集团 OA 的“采购合同台账”；以及把销售合同录入“销售合同台账”（首页点“销售合同台账”→“新建”，合同类型=销售合同，上传附件，付款方式按合同或填“无”，合同说明=甲方名称+合同商品摘要，保存并新建）。当用户说“录入销售采购合同”“OA录入合同”“采购合同台账”“销售合同台账”“销售合同录入”“录销售合同”“按文件夹批量录合同”“保存并新建”，或给出合同图片/PDF并要求走 OA 合同流程时，必须使用本 Skill。不要与飞书多维表格录入混淆。
compatibility: 需要已登录的 Edge（首选 OpenCode Browse 扩展；OpenCode Browse 不可用时回退 Kimi WebBridge、Orca Computer/Windows UI 自动化，含原生文件选择框）；仅适用于已获用户授权的 OA 账号。
---

# OA 合同录入（采购合同台账 / 销售合同台账）

目标是在不重复、不漏录的前提下完成“取数 → 上传 → 填表 → 保存 → 台账核验”。

## 总则（两种台账都适用）

- **每次只录一个合同**：完成一个合同的录入，点保存并点“保存并新建”成功、表单清空后，再开始下一个合同。不要并行开多个新建页。
- **直接保存并新建（主人 2026-12-16 授权）**：填完并回读核对无误后直接点“保存并新建”，不用再停下来等主人确认；保存成功后回台账取合同编号并给 PDF 改名。只有遇到字段矛盾或拿不准时才停下来问主人。
- 先完整保存并核验第一份，再批量处理后续合同。
- **浏览器操作首选 OpenCode Browse（用户真实 Edge，主方案）**：开始前运行
  `python C:\Users\yesli\.agents\skills\yeslip-oa-oainputskill\scripts\browse_ready.py`，
  退出码 0（Relay running、extension connected、browser = Edge）才继续；relay 未运行时脚本会自动后台拉起并核对 Edge 扩展已配对。若失败，先看 `browse status`，确认 Edge 已打开且 browse 扩展启用/已配对；不要因为内置浏览器更方便就改用内置浏览器。
  - 任务标签：销售合同用 `--id oa-sales-contract-entry`，销售采购合同用 `--id oa-sales-purchase-contract-entry`，标签组统一 `"OA合同录入"`。打开/复用：`browse tabs new --id <id> --group "OA合同录入" --url "<门户URL>" --keepOpen`（同名标签已存在时返回原标签不跳转）；刷新用 `browse navigate --tab <id> --url "<URL>"`；需要复用用户已开的 OA 标签时请用户点击该标签上的 browse 扩展按钮借出（`browse tabs` 会出现 lent tab），不要操作用户未借出的标签。
  - 页面读取/点击/填值：`browse snapshot --tab <id>` 取 ref → `browse click`/`browse fill`/`browse type`/`browse press --key Tab`/`browse select`；复杂联动/弹窗用 `python scripts/browse_eval.py <id> <js文件>`（内部 `browse eval --world main --timeout 120000`，能访问页面全局变量且中文引号安全）。
  - 上传附件：`browse upload --tab <id> --selector "<file input 的 CSS 选择器>" --files "<绝对路径>"`（一次一个文件；文件需在 Browse 文件根目录：桌面、下载、文档、`D:\DaliyWork`、`D:\YeslipW`，不在其中先复制到桌面）；无需开启扩展“允许访问文件 URL”。
  - 截图：`browse screenshot --tab <id> --fullPage --path "C:\Users\yesli\Desktop\<名称>.png"`。
  - 收尾：`browse tabs close --tab <id>`（借出的标签会自动归还用户；未经用户要求不要关用户标签）。
- **备用方案：Kimi WebBridge**：仅当 OpenCode Browse 不可用或实际步骤失败时才切换——调用 `kimi-webbridge` Skill，检查 `~/.kimi-webbridge/bin/kimi-webbridge status`（需 running:true 且 extension_connected:true）；恢复后按旧 WebBridge 写法操作（下列文档中保留的 WebBridge/curl/KimiCU 写法均属备用路径）。Windows 下 WebBridge 请求用独立 UTF-8 JSON 文件 + `curl.exe --data-binary`，用完删除；不要在命令行内联中文 JSON。
- **兜底**：Browse 和 WebBridge 都不行时，用本机 `orca computer` / Windows UI 自动化驱动 Edge（含原生文件选择框）。
- 使用固定标签/会话：销售合同 `oa-sales-contract-entry`，销售采购合同 `oa-sales-purchase-contract-entry`（Kimi 备用时作为 session/标签组）。未经用户要求不要关闭标签组。
- 若 OA 未登录或 Browse 扩展断开，先恢复登录态和连接。未保存的页面丢失时，明确告诉用户从哪一份重新开始。

## 第一步：从磁盘读取合同并建立清单

每次执行都重新读取输入文件，不能凭会话中记住的文件名或图片内容代替。为每份合同记录：

| 字段 | 取值规则 |
|---|---|
| 原文件 | 完整绝对路径和准确文件名 |
| 签订日期 | 优先取合同正文的“签订时间/签订日期”；无正文日期时用文件名开头 6 位数字：`260110` → `2026-01-10` |
| 合同年份 | 签订日期的年份（默认 `2026`） |
| 金额(万元) | 合同含税金额合计 ÷ 10000；例如 400 元 → `0.04`、38260 元 → `3.826` |
| 上级编号 | 文件名末尾的 `BGJ-...` 或 `GHG-...` 完整编号，例如 `BGJ-2026-31-019`；采购合同台账才填 |
| 省份 | 从合同甲方地址/名称推断，写简称或全称（台账里两种都有，如 吉林/吉林省） |
| 合同说明 | 甲方名称 + 合同商品摘要（如“吉林梅花直线轴承”“吉林梅花尾轮”“通辽梅花料斗”）；不要照抄无关设备备注 |
| 付款方式 | 按合同上写的付款方式；合同没有写付款方式时填 `无` |
| 甲方 | 合同中的需方/甲方/买受方 |
| 乙方/合同单位 | 合同中的供方/乙方/出卖人（销售合同台账一般是 北京国华技术有限公司） |

采购合同台账（旧的“销售采购合同”流程）另需固定值：合同类型=`销售采购合同`；合同单位及甲方=`唐山国华科技国际工程有限公司`；乙方=`南通厚普机械科技有限公司`；付款方式=`开票、挂账、付全款`；文件类型=`复印件`；份数=`4`。

如果文件名与合同正文金额不同，按用户指定的规则录入，并在结果中注明。缺少必填数据时不要猜测；跳过该份并清楚报告，其他合同可以继续。

## 快速路径：Playwright 一键脚本（推荐，无需 Kimi WebBridge）

**销售合同台账**的录入已固化成脚本 `scripts/oa_sales_entry.py`，用本机 Python 的 playwright 连接已登录的 Edge，一条命令完成上传附件 + 全部字段填写 + 点“保存并新建” + 回台账取合同编号 + 把 PDF 改名加 `-合同编号`。

**标准用法（推荐，主人日常流程）**：

1. 主人双击桌面 `OA录入Edge.lnk`（用固定配置链接 `C:\Users\yesli\AppData\Local\EdgeOAProfile` 以 `--remote-debugging-port=9222` 启动并打开 OA 登录页），在里面登录 OA，保持窗口开着。
2. 我运行：
   ```powershell
   python C:\Users\yesli\.agents\skills\yeslip-oa-oainputskill\scripts\oa_sales_entry.py `
     --cdp http://127.0.0.1:9222 --pdf "<合同PDF>" --data "<data.json>" --save
   ```
   字段 JSON 示例：
   `{"party_a":"山东寿光巨能金玉米开发有限公司","party_b":"北京国华技术有限公司","unit":"北京国华技术有限公司","year":"2026","amount_wan":3.28,"sign_date":"2026-11-23","payment":"电汇，货到验收合格开票入账次月付清全款","province":"山东省","file_type":"复印件","copies":"4","summary":"金玉米气囊总成"}`
3. 只有在想先看一遍再保存时，才省略 `--save`（填完停在保存前）。

注意：**Edge 必须由快捷方式以调试端口 9222 启动**（或先手动带 `--remote-debugging-port=9222 --user-data-dir=C:\Users\yesli\AppData\Local\EdgeOAProfile` 启动）。OA 的 JSESSIONID 是会话级 Cookie，关掉 Edge 就要重新登录一次。若 9222 连不上，先让主人用快捷方式重新打开并登录。脚本也支持在没有 Edge 时自己复制最小配置副本启动（`--profile-source` 默认本机 Edge 配置，cookie 用 DPAPI 同用户可解），但会话 cookie 通常不可复用，仍需登录。

脚本内部顺序与字段 id 见下方“销售合同台账”表格；它已处理：ant-select 下拉、客户弹窗高级搜索、日历翻月选日期、wf-input 必须真实输入、附件用 set_input_files 不走原生文件框。若脚本某一步报错，按报错提示检查页面，或回退到下面的 OpenCode Browse/DOM 手工步骤（Kimi WebBridge 仅备用）。

说明：`oa_sales_entry.py` 仍是销售合同批量录入最快的一键路径；未开 9222 调试端口、处理采购合同台账或脚本某步失败需要人工接管时，浏览器操作首选 OpenCode Browse（见总则与第二步），Kimi WebBridge 作备用。

## 第二步：从门户进入干净的新建页

1. 打开国华科技集团门户（使用已登录的 Edge 页面，不要重新登录）：
   `http://114.116.12.172:8899/wui/index.html#/main/portal/portal-10-15?menuIds=0,10&menuPathIds=0,10&_key=bzeycv`
2. 在首页“快捷入口”里用真实鼠标点击对应按钮：
   - 采购合同台账 → 点“采购合同台账”
   - 销售合同台账 → 点“销售合同台账”（快捷入口卡片 `div.quickentry-title1` 文本为“销售合同台账”，点击外层带 `title="销售合同台账"` 的卡片）
   点击后会打开新标签页（销售合同台账列表：`#/main/cube/search?customid=72...`）。普通 DOM 点击被拦截或弹窗被阻止时，改用 `browse click --tab <id> --selector ...` 或在 main world 用 `browse_eval.py` 执行点击（Kimi WebBridge 备用时才用 `mouse_click`，也可用 Orca Computer / Windows UI 自动化）。
3. 在台账列表页点右上角“新建”（页面上按钮文字是“新 建”，中间有空格）。会再打开一个“合同台账”新建标签页（`#/main/cube/card?type=1&modeId=27&formId=-95...`）。
4. 不要依赖新建页直达 URL。若显示“暂时没有权限”，返回门户重新从快捷入口进入。
5. 确认是空白新建表单，没有旧附件、旧字段或未关闭弹窗。否则从列表重新新建。
6. 记录操作前台账总数，供最终增量核对。

## 第三步：逐份上传和填表

### 1. 上传附件必须最先进行

- **首选 OpenCode Browse 上传**：先用 `browse snapshot --tab <id>` 或 `browse eval` 找到“上传附件”对应的 `input[type="file"]` 选择器/id，再运行：
  `browse upload --tab <id> --selector "<file input 选择器>" --files "<合同绝对路径>"`
  （一次只传当前一份；文件必须在 Browse 文件根目录：桌面、下载、文档、`D:\DaliyWork`、`D:\YeslipW`，否则先复制到桌面/对应目录）。Browse 会自动触发真实 input/change 事件，无需开启扩展“允许访问文件 URL”。
- 若 Browse 上传失败或不可用，才用原生文件选择框：真实点击打开“上传附件”的文件选择框 → 在“文件名”输入框粘贴当前合同完整路径并回车/点“打开” → 确认页面附件行出现文件名和大小。原生文件对话框在 Windows 上可用 UI 自动化处理：文件名输入框的 `AutomationId=1148`（Class=`Edit`），用 `WM_SETTEXT` 写入完整路径，再点“打开(O)”。
- 只选当前一份，不要在文件对话框按 Ctrl+A。
- 以附件列表出现准确文件名和大小为成功依据；“选择文件: 未选择文件”仍显示并不代表失败。
- Kimi WebBridge 备用时若其 `upload` 因权限失败（需扩展“允许访问文件 URL”），或 CDP `DOM.setFileInputFiles` 失败，直接用上述原生文件框，不要要求用户改扩展设置。

### 2. 采购合同台账（“销售采购合同”流程）的填写顺序

固定顺序：合同类型 → 合同年份 → 合同单位 → 甲方 → 乙方 → 金额和签订日期 → 付款方式 → 上级编号 → 省份 → 文件类型 → 份数 → 合同说明。选择合同类型或合同单位可能清空字段，因此不要在它们之前填普通文本。

- 合同类型：弹窗中选择“销售采购合同”，不是“销售合同”。
- 甲乙方：打开弹窗后进入“高级搜索”，输入完整公司名并搜索，双击精确匹配行。唐山国华的结果可能在第二页；需要时翻页。
- 上级编号：搜索完整 BGJ/GHG 编号，勾选结果，再点击“确定(1)”。
- 合同名称通常由合同类型自动带出“工业品买卖合同”，无需修改。
- 只操作当前可见弹窗。页面可能保留多个隐藏弹窗，先用 `offsetParent` 过滤，避免把文字填入旧弹窗。
- 可读取并用 `scripts/browse_eval.py <tab> <js文件>` 在 main world 注入 [scripts/oa-form-helpers.js](scripts/oa-form-helpers.js)，使用 `window.OAInput.fillSelections`、`fillTextDate` 和 `saveAndNew` 减少机械操作（该 helper 对应采购合同台账旧页面，字段 id 见文件）；Kimi WebBridge 备用时用其 evaluate 注入。

### 3. 销售合同台账（“销售合同”流程）的填写顺序

固定顺序：上传附件 → 合同类型 → 合同单位 → 合同年份 → 甲方 → 金额(万元) → 签订日期 → 付款方式 → 省份 → 文件类型 → 份数 → 合同说明。合同类型和合同单位会联动机清空下方字段，务必先选它们，且不要在此之前填普通文本。

| 字段 | 填法 | 字段 id |
|---|---|---|
| 合同状态 | 默认 `正常` | field8169 |
| 合同单位 | 选 `北京国华技术有限公司`；选后乙方自动带出 | selectfield7048 (field7048) |
| 合同年份 | 选签订日期年份，如 `2026`（选项值 28 对应 2026） | selectfield8615 (field8615) |
| 合同类型 | 点字段选择弹窗 → 双击 `销售合同`（不是“销售采购合同”） | field8501 |
| 甲方 | 客户选择弹窗 → 高级搜索 → `#name` 填写公司全称 → 搜索 → 双击精确匹配行 | field7155 |
| 乙方 | 选完合同单位后自动为 `北京国华技术有限公司`；如没带出再手动选 | field7156 |
| 金额(万元) | 含税总金额 ÷ 10000（400 元 → `0.04`）；自动算出金额(元) `400.0000` | field8172 / field7069 |
| 签订日期 | 必须用日历控件：点 `#datefield7070 .picker-icon` → 翻到目标月份 → 点 `td[title="YYYY-MM-DD"]` | field7070 |
| 付款方式 | 按合同写的付款方式；合同没写就填 `无`（必填） | field7072 |
| 合同名称 | 选合同类型后自动带出 `销售合同`，无需修改 | field7077 |
| 省份 | 甲方所在地，如 `吉林省` | field7081 |
| 文件类型 | 选 `复印件` | selectfield7085 (field7085) |
| 份数 | 填 `4` | field7084 |
| 合同说明 | 甲方名称 + 合同商品摘要，如 `吉林梅花直线轴承`（必填） | field7086 |
| 合同附件 | 最先上传，成功后 field7071 有文件 id、页面显示文件名+大小 | field7071 |
| 默认值 | 几方签署=两方；签订部门=跳汰所；签订人/发起人/送达人=姚劲；登记日期=当天 | — |

销售合同台账操作要点（实测 2026-12-15）：

- 合同单位/合同年份/文件类型是 ant-select：点容器（如 `#selectfield7048`）内的 `.ant-select`，等 `.ant-select-dropdown li` 出现后点文本完全一致的那一项。
- 甲方/乙方是 WeaBrowser 搜索选择器，不是直接输入框：点字段容器里的搜索按钮（`#field7155span` 所在容器下的 `.ant-input-group-wrap button`）打开“客户”弹窗 → 点“高级搜索” → 往 `#name` 填公司全称（原生 setter + input/change 事件） → 点“搜 索” → 等结果 → 对 `td` 文本完全匹配的公司行 `click()` + `dblclick`。弹窗关闭后 #field7155 得值、页面显示公司名。乙方同理（通常自动带出）。
- `wf-input` 输入框（金额 field8172、省份 field7081、份数 field7084）用普通 JS setter 会被 OA 清空，必须用真实输入（Browse `fill`/`type` 后 `browse press --tab <id> --key Tab` 失焦、WebBridge 备用 `fill`、CDP 输入或真实键盘输入后失焦），填完回读确认 value 未变。
- 签订日期只有日历控件，往 hidden input 写值不生效。
- 保存前逐项回读核对：附件文件名、合同类型=销售合同、合同单位、合同年份、甲方、乙方、金额(万元)、签订日期、付款方式、省份、文件类型=复印件、份数=4、合同说明。

### 4. 日期必须通过日历控件选择（采购合同台账）

不要只写隐藏字段 `field7070`。打开签订日期日历，按目标年月调整月份（`.ant-calendar-prev-month-btn` / `.ant-calendar-next-month-btn`），再点击 `td[title="YYYY-MM-DD"]`；确认隐藏值和可见文字都为 `YYYY-MM-DD`。

### 5. 份数必须完成失焦校验

用真实鼠标点击“份数”，用真实键盘输入 `4`，再按 Tab 移出焦点。仅设置 DOM 值、剪贴板粘贴或不移出焦点，OA 可能仍提示“份数未填写”。

## 第四步：保存并防止重复

1. **直接点“保存并新建”**（主人 2026-12-16 起授权，无需再等确认）；点前仍要回读核对所有字段，有矛盾或拿不准才停下来问主人。
2. 保存前逐项核对附件、类型、年份、合同单位、甲乙方、金额、日期、付款方式、上级编号（采购时）、省份、复印件、4 份和合同说明。
3. 第一份点击“保存并新建”后，必须回台账刷新确认：总数增加 1，新记录的日期、金额、甲乙方、省份、摘要均正确，并记下系统生成的合同编号（BGJ-… / GHG-…）。第一份未验证前不要批量继续。
   - **拿到系统合同编号后，把本地合同文件名末尾加上 `-合同编号`**（扩展名前）：`261028-mhgh-吉林梅花氨基酸有限责任公司402261028002-400.pdf` → `...-400-BGJ-2026-31-205.pdf`。重命名前确认目标文件不存在；只改用户指定的那份合同文件。
4. 后续每份点击一次“保存并新建”，等待表单清空。清空且无校验提示才表示保存完成；保存较慢时先等待再读值，不要重复点击。**表单清空后才开始录入下一个合同**（不要提前开新表单）。
5. 若出现校验提示，记录尚未保存，修复当前字段后重新核对，再保存。不要新建另一份来绕过错误。
6. 最后一份保存后刷新台账，确认总数 = 初始数 + 成功份数，并核对本批系统编号连续、附件和主要字段完整。抽查至少一条详情，确认上级编号实际保存；列表未显示该列不等于未保存。

## 常见失败恢复

- **弹窗未加载导致 `querySelectorAll` 读取不到元素**：先查看已完成字段，从失败的弹窗继续，延长等待，不要重传附件或重填全部字段。
- **甲方已选中但弹窗未关闭**：确认字段已选中后关闭弹窗，从乙方继续。
- **日期提示未填写**：隐藏值有日期也可能未被控件接受，重新通过日历选择并检查可见文字。
- **份数提示未填写**：真实键盘重新输入 4，按 Tab 失焦后再保存。
- **金额/省份/份数被清空**：说明值没有走真实输入事件，改用 Browse `fill`/`type` + `press Tab`（或备用 WebBridge fill / 真实键盘输入）重新填并回读确认。
- **浏览器关闭或登录失效**：不要假设已保存。先回台账核对，再从第一份未入库合同继续。
- **附件错误或顺序错误导致字段被清空**：不要保存，放弃当前新建页，从列表重新新建。
- **点了保存并新建后表单没清空/出现校验红字**：说明没保存成功，按校验提示补齐后再保存，不要重复点。

## 完成汇报

报告成功份数、台账前后数量、本批合同编号范围、本地合同改名后的完整路径，以及任何跳过或异常合同。只有全部核验通过才说“无漏录、无重复”；未验证的项目要单独说明。

## 备用方案：Kimi WebBridge（仅 OpenCode Browse 不可用时）

1. 调用 Skill 工具加载 `kimi-webbridge`，检查 `~/.kimi-webbridge/bin/kimi-webbridge status`（需 `running:true` 且 `extension_connected:true`）；异常按 kimi-webbridge skill 的 `references/operations.md` 处理。
2. 原 WebBridge 流程：固定 session（`oa-sales-purchase-contract-entry` / `oa-sales-contract-entry`）；每个请求用独立 UTF-8 JSON 文件 + `curl.exe --data-binary` 发到 `http://127.0.0.1:10086/command`，请求后删除临时文件；`navigate`/`find_tab`/`evaluate`/`upload`/`mouse_click` 等按 kimi-webbridge skill；原生文件框与真实键盘输入用 `kimi-cu-win` / `orca computer`。
3. 业务顺序（附件→合同类型→合同单位→其他字段）、字段核对、保存并新建、合同编号回填等规则完全不变；最终汇报注明“OpenCode Browse 不可用，使用 Kimi WebBridge 备用方案”。
