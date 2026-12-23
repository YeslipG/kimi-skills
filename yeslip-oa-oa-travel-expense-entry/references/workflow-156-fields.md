# 泛微 E-cology 差旅费报销单（workflowid=156）字段映射

适用于 `http://114.116.12.172:8899/spa/workflow/static4form/...workflowid=156...` 创建页。
不同环境/表单版本字段 id 可能变化——先按「通用字段探测」一节核对，再套用本表。
（下列字段 id 于 2026-09-01 实测验证通过）

## 主表字段

| 字段 id | 标签 | 类型 | 说明 |
|---|---|---|---|
| `requestname` | 标题 | text | 自动带出「差旅费报销单-姓名-日期」 |
| `field6416` | 发起部门 | browse | 创建人部门，自动带出 |
| `field6417` | 发起日期 | date | 自动带出当天 |
| `field6418` | 出差人姓名 | browse | 自动带出创建人 |
| `field8769` | 公司名称 | select | 必填。选项 id 为 "0"~"6"，见下表 |
| `field7731` | 项目名称 | browse | 可空 |
| `field7871` | 财务会计审核 | browse（人员） | **必填，默认办理人：`程雯雯`（`id="58"`，唐山国华科技国际工程有限公司财务部）**；注意姓「程」非「陈」，该字段人员池共 3 人（程雯雯/刘丽萍/宋芒芒） |
| `field6423` | 出差事由 | textarea | |
| `field6424` | 备注 | textarea | |
| `field6553` | 金额合计 | 数值 | 明细小计联动自动算，不要手写 |
| `field6554` | 金额合计大写 | 只读联动 | getFieldValue 读到的是数字，但页面显示自动转中文大写；不要 changeFieldValue 写它（会把值清空，需 `WfForm.triggerFieldBindEvent("field6553")` 恢复） |
| `field8636` | 附件上传 | 附件（Plupload） | 对应 `tr` 含「附件上传」的 `input[type="file"]`（`id="html5_..."`）；上传成功后 `getFieldValue("field8636")` 返回服务器附件文档 ID（如 `"57595"`） |

公司名称选项（实测）：0=唐山国华科技有限公司，**1=唐山国华科技国际工程有限公司**，
2=北京国华科技集团有限公司，3=北京国华技术有限公司，4=唐山国华科技洁净煤技术有限公司，
5=唐山国华科技矿山装备有限公司，6=唐山班班机械制造有限公司。
用 `WfForm.getSelectShowName("field8769")` 验证选中项。

## 明细表字段（行后缀 `_0`, `_1`, …）

加行：`WfForm.addDetailRow("detail_1", {})`，每次加一行，间隔 ~400ms。

| 字段 id | 列 | 说明 |
|---|---|---|
| `field6464_i` | 出发时间 | **纯日期控件**，只接受 `YYYY-MM-DD`，带时分秒会被拒（值变空） |
| `field6425_i` | 车种 | 如「高铁二等座」「汽车」「出租车」 |
| `field6426_i` | 车次 | 如「G98」，汽车/出租车可空 |
| `field6427_i` | 起点 | |
| `field6428_i` | 到达时间 | 纯日期，同上 |
| `field6429_i` | 终点 | |
| `field6430_i` | 车船费 | 金额，字符串如 "671.00" |
| `field6431_i` / `field6432_i` | 开车补助 标准/金额 | |
| `field6433_i` / `field6434_i` | 途中补助 标准/金额 | |
| `field6435_i` / `field6436_i` | 住宿补助 标准/金额 | |
| `field9316_i` | 市内交通费 | 注意 id 跳号，不是 6437 |
| `field6438_i` | 旅馆费 | |
| `field6439_i` | 其他 | 退票费、杂费等 |
| `field6440_i` | 小计 | 自动联动，无需填写 |

## 通用字段探测（遇到陌生表单/字段 id 对不上时）

1. Browse snapshot 的 @e 引用没有字段标签，直接用 JS（Browse 模式用 `scripts/browse_eval.py <tab> <js文件>`，主世界 `--world main`；Kimi 备用时用 evaluate）：
   - 列出可见输入框：`document.querySelectorAll("input,textarea,select")`，过滤 `getBoundingClientRect().width>0`
   - 找字段标签：对每个 `input[id^=field]`，取 `el.closest("td").previousElementSibling.innerText`
2. 明细表列头：取某字段 `closest("table")`，读表头行 `innerText`，注意二级表头（标准/金额）会导致列错位，
   **以截图肉眼核对为准**。
3. 截图确认整体布局后再动手填。

## 页面行为要点（实测）

- 页面暴露 `window.WfForm` API（E9 SPA）：`changeFieldValue(fieldMark,{value})`、`getFieldValue`、
  `getSelectShowName`、`addDetailRow`、`triggerFieldBindEvent`。**一律用 WfForm API 写字段**，
  直接改 DOM value 不进 React 状态，提交会丢。
- select 字段：选项 id 是字符串序号（"0","1",…），可用 changeFieldValue 直接设，设完用 getSelectShowName 验证。
- 下拉菜单在两次 eval 调用之间会自动关闭（Browse 与 Kimi WebBridge 同理），「开下拉+点选项」必须放在同一次 eval 里——
  所以优先用 changeFieldValue 绕过下拉。
- 金额联动：填完明细金额后小计/合计自动算；若无反应，对该金额字段 `triggerFieldBindEvent`。
- 页面提交按钮「提 交」在 snapshot 顶部；**永远先让用户确认再点**。

## 财务会计审核（`field7871`）实测细节（2026-12-10 验证）

- 人员池仅 3 人：
  - **`程雯雯`**（`id="58"`，行政岗，唐山国华科技国际工程有限公司财务部）— **默认办理人**
  - `刘丽萍`（行政岗，唐山国华科技国际工程有限公司财务部）
  - `宋芒芒`（行政岗，北京国华科技集团有限公司财务部）
- **注意同音字**：口头常说「陈雯雯」，但 OA 实际姓名为 **`程雯雯`**；手打「陈雯雯」不会命中，红星 `*` 保留且 `getFieldValue("field7871")` 为空。
- 选中方式（二选一）：
  1. 直接调用 API：`WfForm.changeFieldValue("field7871", { value: "58", specialobj: [{ id: "58", name: "程雯雯" }] })`；
  2. 点击 `field7871` 所在 `td` 内的放大镜按钮（`button.ant-btn-icon-only`），在 `.wea-browser-modal` 中点击包含 `程雯雯` 的行。
- 验收标准：`WfForm.getFieldValue("field7871") === "58"`、`WfForm.getBrowserShowName("field7871") === "程雯雯"`，页面显示蓝字「程雯雯」且右侧红星 `*` 消失。

## 附件上传（`field8636`）实测细节（2026-12-10 验证）

- 页面存在多个 `input[type="file"]`（如签字意见的隐藏图片框），筛选条件：元素所在 `closest("tr").innerText` 包含 `"附件上传"`。
- **Browse 首选**：先用 `browse eval` 找到包含「附件上传」的 `tr` 内的 `input[type="file"]` 的 id，再执行 `browse upload --tab oa-travel-expense --selector "#<input id>" --files "<绝对路径>"`；文件必须在 Browse 文件根目录（桌面、下载、文档、`D:\DaliyWork`、`D:\YeslipW`）。会自动触发真实 `change` 事件，无需扩展权限。
- **Kimi WebBridge 备用**：其 `upload` 动作要求 Edge 扩展开启「允许访问文件 URL」，默认关闭时会报 `extension_error`；此时直接调用 `scripts/webbridge_upload_dt.py`，在页面内通过 `DataTransfer` + `new File([bytes], uploadName, {type})` 赋值给目标 `input[type="file"].files` 并派发 `change` 事件，触发 Plupload 真实上传至 OA 服务器。
- 若上传纸质单据照片且拍摄方向歪斜/横置，先用 Pillow 旋正并重命名为 `差旅费报销单-<姓名>-<发起日期>.jpg` 再上传。
- 验收标准：`WfForm.getFieldValue("field8636")` 返回非空文档 ID（如 `"57595"`），且附件行可见蓝字文件名与大小。
