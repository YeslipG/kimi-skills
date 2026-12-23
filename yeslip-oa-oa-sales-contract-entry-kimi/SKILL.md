---
name: yeslip-oa-oa-sales-contract-entry-kimi
description: |
  Use this skill whenever the user asks to enter, upload, or record a sales contract into the OA system / 销售合同台账 / 合同台账, especially when they provide a contract PDF or say to follow the same OA contract entry process. This skill extracts contract fields from the attachment, opens the logged-in OA page via OpenCode Browse (fallback: Kimi WebBridge), fills the new sales contract ledger form, uploads the contract attachment, verifies every required field, and stops before final save unless the user explicitly asks to save.
  当用户需要将销售合同录入OA系统"销售合同台账"、上传合同附件、或按相同流程录入合同时，必须使用此skill。即使只说"录合同"、"传合同"、"合同台账"也应触发。
---

# OA Sales Contract Entry (OpenCode Browse primary / Kimi WebBridge fallback)

Use this skill to 录入新销售合同到 OA 的"销售合同台账". The goal is speed with verification: extract once, fill via OpenCode Browse on the user's real Edge, verify the form, and avoid final submission unless explicitly approved. Kimi WebBridge is kept only as fallback.

> **Prerequisite（首选 OpenCode Browse）**：先确认 Browse 就绪（本机 Edge 扩展已安装并配对）：
> ```powershell
> python C:\Users\yesli\.agents\skills\yeslip-oa-oa-sales-contract-entry-kimi\scripts\browse_ready.py
> ```
> 退出码 0（Relay running、extension connected、browser = Edge）才继续；relay 未运行时脚本会自动后台拉起。若失败，先看 `browse status` 并确认用户 Edge 已打开、browse 扩展已启用/配对。
> **仅当 OpenCode Browse 不可用或实际步骤失败时**，才回退 Kimi WebBridge：加载 `kimi-webbridge` Skill，检查 `~/.kimi-webbridge/bin/kimi-webbridge status`（需 `running:true` 且 `extension_connected:true`），异常按 `kimi-webbridge` 的 `references/operations.md` 处理；最终汇报注明回退原因。

---

## 必须遵守的核心规则

填表顺序非常重要，**不能调整**。OA 表单存在联动逻辑，顺序错了会导致已填内容被清空。

**固定顺序如下：**

1. **先上传合同附件**。
2. **再选择 `合同类型` 为 `销售合同`**。
3. **再选择 `合同单位` 为 `北京国华技术有限公司`**。
4. **最后填写其他字段**。

> ⚠️ 如果先填了金额、名称等，再改 `合同类型` 或 `合同单位`，页面可能清空已经填写的内容。
> **只要顺序错了、字段被清空了、附件不对了，就不要在旧表单上修补，直接放弃当前新建页，回到列表重新新建。**

---

## Success criteria

The task is complete when the OA new contract form is filled and visibly verified with these fields:

- 合同附件: exactly the user-provided contract file, not extra files.
- 合同类型: 销售合同.
- 合同年份: year from the contract date.
- 合同单位: 北京国华技术有限公司, unless the user says otherwise.
- 甲方: the party identified in the contract as 甲方 or 买受方.
- 乙方: 北京国华技术有限公司.
- 金额: the contract tax-included total, using the OA field unit.
- 付款方式: 开票挂账付全款, unless the user says otherwise.
- 合同名称: the attachment filename.
- 省份: province/region inferred from 甲方地址.
- 文件类型: 复印件.
- 份数: 2.
- 合同说明: the attachment filename.

Stop on the filled form before clicking 保存 / 保存并新建 / 提交, unless the user explicitly instructs final saving.

---

## Inputs to extract

From each contract PDF/image:

1. **文件名**: use the exact basename, including extension.
2. **合同日期**: use order date, signing date, or document date. If multiple dates exist, prefer the contract/order date that identifies the transaction.
3. **合同年份**: `YYYY` from 合同日期.
4. **含税金额总计**: extract the total tax-included amount in yuan.
5. **甲方名称/买受方名称** and **甲方地址/买受方地址**: fill OA `甲方` with the identified 甲方 or 买受方 name, and use the address to infer 省份.
6. **乙方/合同单位**: usually 北京国华技术有限公司.

If the OA field label is `金额(万元)`, convert yuan to ten-thousand yuan. Example: `38260` yuan -> `3.826000` 万元. Do not enter raw yuan into a 万元 field.

---

## Workflow

### Step 1: Read the contract first

- Use PDF/OCR tools to extract text and tables.
- Prepare a small field checklist before opening OA.
- If a required value is ambiguous, stop and ask before browser entry.

### Step 2: Open OA via OpenCode Browse（Kimi WebBridge 备用）

使用一个本任务的命名标签 `oa-contract`（标签组 `"OA销售合同"`）隔离操作：

```powershell
browse tabs new --id oa-contract --group "OA销售合同" --url "http://114.116.12.172:8899/wui/index.html#/main/portal/portal-10-15?menuIds=0,10&menuPathIds=0,10&_key=7um3hj" --keepOpen
```

- 已有同名标签时 `browse tabs new --id` 会直接返回已有标签、不重新跳转；需要刷新用 `browse navigate --tab oa-contract --url "<url>"`。用 `browse tabs --group "OA销售合同"` 查看本任务标签。
- 若用户已在 Edge 打开 OA 页面并希望复用原标签：请用户点击该标签上的 browse 扩展按钮把标签借给代理（`browse tabs` 会列出 lent tab），不要控制用户未借出的标签；否则直接新开后台标签即可共享用户 Edge 的登录态。
- 若未登录，让用户先在该 Edge 窗口登录，再继续。

### Step 3: Enter the sales contract ledger

- 用 `browse snapshot --tab oa-contract` 读取页面，找到右侧 `销售合同台账` 快捷入口或已有 `合同台账` 标签页（`browse tabs --group "OA销售合同"` 查看是否已打开）。
- 用 `browse click --tab oa-contract --ref <snapshot ref>` 或 `--selector <CSS/Playwright 选择器>` 点击；如弹窗提示上一步页面/工程将自动退出，点击 `确定`。
- 在台账列表页再次 `browse snapshot --tab oa-contract`，点击右上角 `新建` 按钮。
- 复杂弹窗/组件点击无效时，可用 `python scripts/browse_eval.py oa-contract <js文件>`（内部 `browse eval --tab oa-contract --world main`）执行 `selector.click()` 或在主世界等待并点选；不要用地址栏 `javascript:`，不要把多步弹窗拆开处理。

**进入干净的新建页**：
- 进入新建表单后，确认页面标题是 `合同台账`，且是空白表单（用 `browse snapshot --tab oa-contract` 或 `browse eval` 读页面）。
- 如果页面上已有残留附件、残留字段、弹窗未关闭，**直接退出当前新建页，重新从列表点 `新建`**。

### Step 4: Upload the attachment first

**必须第一步就做，顺序不能变。**

- 用 `browse snapshot --tab oa-contract` 或 `browse eval` 定位 `上传附件` / `选择文件` 控件，确认目标 `input[type="file"]` 的 CSS 选择器/id（页面可能有多个隐藏 file input，选属于“上传附件”的那个）。
- 用 Browse 上传（精确文件、一次一个）：

```powershell
browse upload --tab oa-contract --selector "<file input 的 CSS 选择器>" --files "<绝对路径>"
```

- 文件必须位于 Browse 文件根目录（桌面、下载、文档、`D:\DaliyWork`、`D:\YeslipW`）；不在其中时先复制到桌面/对应根目录再上传。Browse 会自动触发真实 input/change 事件，不需要扩展“允许访问文件 URL”。只有回退 Kimi WebBridge 时才使用其 `upload`（旧命令见文末备用方案）。

> ⚠️ **Upload rules**:
> - Upload exactly the provided contract file. Do not rename, do not upload other files.
> - Avoid selecting multiple files. Do not use `Ctrl+A` in the file dialog.
> - After upload, use `browse snapshot --tab oa-contract` / `browse eval` to verify the attached filename and size row appears before filling the rest.
> - **注意**：OA 可能仍显示 `选择文件: 未选择任何文件`，这不代表失败。只要附件列表里出现了正确的文件名和大小，就认为附件已上传成功。
> - If extra files are accidentally attached, **当前表单不能继续用，必须退出重新新建**.

### Step 5: Fill fixed and extracted fields

**前三步完成后，才填写下面这些字段。推荐顺序如下：**

1. **合同年份**：例如 `2026`。
2. **甲方**：选择 PDF 识别出的甲方或买受方，例如 `内蒙古伊品生物科技有限公司`。
3. **乙方**：选择 `北京国华技术有限公司`。
4. **金额(万元)**：例如 `2.483000`。
5. **付款方式**：`开票挂账付全款`。
6. **合同名称**：PDF 文件名。
7. **省份**：例如 `内蒙古`。
8. **文件类型**：`复印件`。
9. **份数**：`2`。
10. **合同说明**：PDF 文件名。

Use `browse fill` for text inputs and `browse click`/`browse eval` for dropdowns/combos/搜索弹窗. Always `browse snapshot --tab oa-contract` first to get current refs（页面变化后 ref 失效，需重新 snapshot）. 可对普通文本/金额/份数使用 `browse fill` 或 `browse type`，对需要失焦校验的字段再用 `browse press --tab oa-contract --key Tab` 并读回；复杂弹窗（甲方/乙方/合同类型）可在 main world 用 `python scripts/browse_eval.py oa-contract <js文件>` 一次脚本完成“打开→等待→点选→读回”。

| OA field | Value | How to fill |
|---|---|---|
| 合同类型 | 销售合同 | **必须在附件之后、合同单位之前填写。** Click combo → snapshot list → click `销售合同` row. Do NOT pick `销售采购合同`. |
| 合同年份 | extracted year | `fill` or click combo and select exact year. |
| 合同单位 | 北京国华技术有限公司 | **必须在合同类型之后填写。** Expand combo, select exact item. |
| 甲方 | extracted 甲方 or 买受方 | `fill` with the name. |
| 金额 / 金额(万元) | extracted total, converted if 万元 | `fill` with the numeric value. |
| 付款方式 | 开票挂账付全款 | `fill` or select from combo. |
| 合同名称 | exact attachment filename | `fill` with filename. |
| 省份 | province from 甲方地址 | `fill` or select from combo. |
| 文件类型 | 复印件 | Select from combo. |
| 份数 | 2 | `fill` with "2". |
| 合同说明 | exact attachment filename | `fill` with filename. |

> **甲方和乙方**一般是搜索选择控件，不是普通文本框。打开搜索弹窗后，在搜索框输入公司全称，点击搜索，再双击或点击精确匹配的公司行。

### Step 6: Verify and stop

- 用 Browse 截图做视觉核对（路径需在 Browse 文件根目录内，如桌面）：

```powershell
browse screenshot --tab oa-contract --fullPage --path "C:\Users\yesli\Desktop\销售合同录入_核对.png"
```

- 用图片读取工具查看截图，并用 `browse snapshot --tab oa-contract` / `browse eval` 读回各必填字段，确认每一项正确。
- Tell the user the form is filled and not saved.
- **Only** click 保存 / 保存并新建 if the user explicitly asks to save（用 `browse click --tab oa-contract --ref ...` 或 `browse eval` 点击，并等待页面响应）。

---

## Browser control guidance (OpenCode Browse)

Always prefer `browse snapshot --tab oa-contract` + refs over raw CSS selectors — refs cache elements by role/text and survive CSS class hash changes; after navigation/rerender, re-snapshot.

- **For combo boxes** (合同单位, 合同年份, 文件类型): `browse click` to expand, `browse snapshot` to read options, `browse click` the exact option row（或 main world `browse_eval.py` 一次脚本完成展开+等待+点选）.
- **For 合同类型**: the field may open a search/list popup. Use `browse snapshot` to read rows, then click the `销售合同` row (`browse click --tab oa-contract --ref ...` or `--clickCount 2` for a double-click). If the popup has no obvious OK button, clicking the full row may directly return the value.
- **If the tab is lost/closed**: `browse tabs --group "OA销售合同"`；没有就 `browse tabs new --id oa-contract --group "OA销售合同" --url "<门户>" --keepOpen` 重新进入并从干净新建页开始；不要操作其他用户标签。
- **Before final verification**: use `browse snapshot --tab oa-contract`（或 `browse eval`）读回所有字段。
- **Do not rely on one snapshot** after window changes; re-query with fresh `snapshot`.
- 需要真实输入事件的字段（如 wf-input 金额/份数/省份）：优先 `browse fill` 或 `browse type`，再 `browse press --tab oa-contract --key Tab` 失焦并读回确认值未被清空。

---

## 出错恢复规则

### 1. 附件上传错了

**现象**：
- 上传了多个文件。
- 上传了不是本次合同的文件。
- 附件区没有出现正确 PDF。

**处理**：
1. 不要保存。
2. 关闭当前新建页。
3. 回销售合同台账列表。
4. 重新点 `新建`。
5. 从上传附件重新开始。

### 2. 顺序错了

**现象**：
- 先填了金额、名称等，再选合同类型或合同单位。
- 选择合同类型/合同单位后字段被清空。

**处理**：
- **直接放弃当前新建页，重新来。不要补旧表单。**

### 3. 弹窗选项点击不生效

**处理**：
- 先确认弹窗确实在前台（`browse snapshot --tab oa-contract`）。
- 对精确匹配的 `DataItem` 行尝试双击（`browse click --tab oa-contract --ref <ref> --clickCount 2`）或在 main world 用 `browse_eval.py` 执行点击。
- 如果仍不生效，按 `Esc`（`browse press --tab oa-contract --key Escape`）关闭弹窗，再重新打开该字段选择。
- 不要用浏览器地址栏执行脚本，容易被 Edge 当成搜索并离开 OA 页面。

### 4. 浏览器跳走或标签页混乱

**处理**：
- 先 `browse tabs --group "OA销售合同"` 找标题为 `销售合同台账` 或 `合同台账` 的标签页。
- 如果没有，就 `browse tabs new --id oa-contract --group "OA销售合同" --url "<门户>" --keepOpen` 从 OA 门户重新进入。
- 如果当前新建表单状态不确定，直接回列表重新新建。

---

## Known OA quirks

- The right-side portal shortcut may not show `销售合同台账` at first. If a `合同台账` tab is already open, using `find_tab` + `click` is faster.
- The contract type selector may show a modal titled `合同类型`; rows can include `外购合同`, `销售合同`, `销售采购合同`. Choose exactly `销售合同`, not `销售采购合同`.
- The form may visually show a file input text like `选择文件: 未选择文件` even after upload; trust the uploaded attachment row above it if the filename and size are visible.
- Screen scaling does not affect Browse snapshot refs, but always verify via screenshot (`browse screenshot --tab oa-contract --fullPage --path "..."`) if coordinates were ever used.
- **填表顺序是硬性要求**：附件 → 合同类型 → 合同单位 → 其他字段。任何顺序错误都可能导致字段联动清空。

---

## 备用方案：Kimi WebBridge（仅 OpenCode Browse 不可用或步骤失败时）

1. 调用 Skill 工具加载 `kimi-webbridge`，检查 `~/.kimi-webbridge/bin/kimi-webbridge status`（需 `running:true` 且 `extension_connected:true`）；异常按 kimi-webbridge skill 处理。
2. 原命令：`navigate`（`newTab:true`，session `oa-contract`）；`find_tab` 复用已打开的 `合同台账` 标签；`snapshot`/`click`/`fill`/`upload`（`curl -s -X POST http://127.0.0.1:10086/command -H 'Content-Type: application/json' -d '{"action":"...","args":{...},"session":"oa-contract"}'`）；截图 `bash "C:/Users/yesli/.agents/Skills/kimi-webbridge/scripts/screenshot.sh" -s oa-contract`。
3. 所有“必须遵守的核心规则 / 填表顺序 / 出错恢复规则 / 验收标准 / UI Automation reference”保持不变；最终汇报注明“OpenCode Browse 不可用，使用 Kimi WebBridge 备用方案”。

## UI Automation reference (supplementary)

When WebBridge controls are insufficient, the OA form can also be driven via UI Automation. Common control types and patterns:

```text
Button       按钮，例如 新建、上传附件、搜索图标
ComboBox     下拉框，例如 合同单位、合同年份、文件类型
Edit         文本输入框，例如 金额、付款方式、合同名称、省份、份数、合同说明
DataItem     表格单元格或弹窗搜索结果
Hyperlink    已选择的甲方/乙方/附件链接
```

Recommended patterns:
- `新建`、`上传附件`：优先用 `InvokePattern.Invoke()`。
- 下拉框：用 `ExpandCollapsePattern.Expand()` 展开，再选择精确文本的 `MenuItem`。
- 甲方/乙方/合同类型弹窗：搜索后优先双击精确匹配的 `DataItem` 行。
- 文本框：用 `ValuePattern.SetValue()` 写入，避免键盘输入丢字。

### PowerShell/UIA example snippets

**Find and click a button:**
```powershell
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$root = [System.Windows.Automation.AutomationElement]::RootElement
$cond = New-Object System.Windows.Automation.AndCondition `
  ([System.Windows.Automation.PropertyCondition]::new(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::Button
  )),
  ([System.Windows.Automation.PropertyCondition]::new(
    [System.Windows.Automation.AutomationElement]::NameProperty,
    '新 建'
  ))

$btn = $root.FindFirst([System.Windows.Automation.TreeScope]::Subtree, $cond)
if (-not $btn) { throw '未找到新建按钮' }
$btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
```

**Set value on an Edit near coordinates:**
```powershell
function Set-EditNear([int]$x, [int]$y, [string]$value) {
  $root = [System.Windows.Automation.AutomationElement]::RootElement
  $cond = [System.Windows.Automation.PropertyCondition]::new(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::Edit
  )
  $els = $root.FindAll([System.Windows.Automation.TreeScope]::Subtree, $cond)
  $best = $null
  $dmin = 99999

  foreach ($e in $els) {
    $r = $e.Current.BoundingRectangle
    if (-not [double]::IsInfinity($r.X) -and $r.Width -gt 100 -and $r.Height -gt 20) {
      $d = [Math]::Abs([int]$r.X - $x) + [Math]::Abs([int]$r.Y - $y)
      if ($d -lt $dmin) {
        $dmin = $d
        $best = $e
      }
    }
  }

  if (-not $best -or $dmin -gt 100) {
    throw "edit near $x,$y not found"
  }

  $best.SetFocus()
  Start-Sleep -Milliseconds 80
  $best.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($value)
}
```

**Select a ComboBox item near coordinates:**
```powershell
function Select-ComboItemNear([int]$x, [int]$y, [string]$name) {
  $root = [System.Windows.Automation.AutomationElement]::RootElement
  $cond = [System.Windows.Automation.PropertyCondition]::new(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::ComboBox
  )
  $els = $root.FindAll([System.Windows.Automation.TreeScope]::Subtree, $cond)
  $combo = $null
  $best = 99999

  foreach ($e in $els) {
    $r = $e.Current.BoundingRectangle
    if (-not [double]::IsInfinity($r.X)) {
      $d = [Math]::Abs([int]$r.X - $x) + [Math]::Abs([int]$r.Y - $y)
      if ($d -lt $best) {
        $best = $d
        $combo = $e
      }
    }
  }

  if (-not $combo -or $best -gt 120) {
    throw "combo near $x,$y not found"
  }

  $combo.SetFocus()
  Start-Sleep -Milliseconds 100
  $combo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
  Start-Sleep -Milliseconds 350

  $itemCond = New-Object System.Windows.Automation.AndCondition `
    ([System.Windows.Automation.PropertyCondition]::new(
      [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
      [System.Windows.Automation.ControlType]::MenuItem
    )),
    ([System.Windows.Automation.PropertyCondition]::new(
      [System.Windows.Automation.AutomationElement]::NameProperty,
      $name
    ))

  $item = $root.FindFirst([System.Windows.Automation.TreeScope]::Subtree, $itemCond)
  if (-not $item) { throw "item $name not found" }

  try {
    $item.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  } catch {
    $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
  }
}
```

---

## Final response format

When done, respond concisely in Chinese:

```text
已填好并停在表单页，未点"保存/保存并新建"。

已核对：合同类型、年份、合同单位、甲方、乙方、金额、付款方式、合同名称、省份、文件类型、份数、附件和合同说明。
金额按页面单位填写为：[value]。
```

If something could not be completed, state the exact blocker and the current safe state.
