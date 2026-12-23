---
name: yeslip-finance-income-entry
description: 把收款截图（银行到账一条条的横条截图、付款凭证）识别后查重录入 3_Income.xlsx 的"2026国华收款"表。截图金额单位是万元，统一换算成元；按 金额+付款单位+日期 查重，重复的不录、可疑的单列提醒。触发词："录入income"（主人固定说法，收到即直接执行全流程，不再确认）、"录入收款"、"收款截图录入"、"到账截图记账"、"3_Income 收款表"、"国华收款表录入"、"把这几个收款记录进去"。
---

# 收款截图查重录入台账

固定流程：**SoMark 识别 → 结构化 → 万元换元 → 查重 → 备份 → 追加写入 → Excel 重算 → 校验 → 报告**。

钱和账，宁可多报一句可疑，也不要自作聪明合并或跳过。

## 前置

- 目标表：**以用户当次指定的 3_Income.xlsx 路径为准**（未指定时用 `C:\Users\yesli\Desktop\3_Income.xlsx`），工作表按年份/公司取（如 `2026国华收款`；B=序号、C=收款金额(元)、D=付款单位、E=经办日期、F=收款形式、G=备注）。
- **不要动 `D:\YeslipW\021-Daily\0-Management\3_Income.xlsx`**（主人 2026-12-21 定）；只改用户指定文件，也不在别的目录另存/同步副本。
- 脚本：
  - 识别：`C:\Users\yesli\.agents\skills\yeslip-doc-handwritten-reconciliation\scripts\somark_ocr.py`
  - 录入：本 skill 的 `scripts/income_append.py`
- 先确认表没被 Excel 打开（目录里没有 `~$3_Income.xlsx`）；脚本自己也会拦。
- 本流程只记收入，不记支出。

## 1. 收图

微信里的图片路径常在
`C:\Users\yesli\Documents\xwechat_files\<账号>\temp\RWTemp\<年-月>\<hash>\*.png`，
**先复制**到 `%TEMP%\income-entry-<时间戳>\inputs\`（微信临时目录会被清），并保留"第几张图 → 哪笔记录"的对应关系。

这类截图常常是一条细横条（约 650×33 像素），直接识别会掉字，先放大 6 倍：

```powershell
python -c "from PIL import Image; import glob,os; [Image.open(p).convert('RGB').resize((Image.open(p).width*6, Image.open(p).height*6), Image.LANCZOS).save(p.replace('.png','_x6.png')) for p in glob.glob(r'<inputs>\*.png') if not p.endswith('_x6.png')]"
```

## 2. SoMark 识别

```powershell
python C:\Users\yesli\.agents\skills\yeslip-doc-handwritten-reconciliation\scripts\somark_ocr.py `
  -d "<inputs>" -o "<ocr>"
```

产出 `<图名>.blocks.json`，识别结果通常是一个 `<table><tr><td>日期</td><td>收 …</td><td>金额</td><td>形式</td><td>银行</td></tr>…`。
**一个 `<tr>` 就是一笔**，一张图可能两笔（`img8` 那种），漏读 `<tr>` 就漏账。

SoMark 在银行截图上常见的错：

| 图上 | SoMark 常读成 | 处理 |
|------|---------------|------|
| 通辽梅花 | 通过梅花 | 按台账既有客户名纠正 |
| 货款 | 贷款 | 摘要按"货款" |
| 收 黑龙江伊品…-配件款 | 收…-配件款（对的） | 直接用 |

价格数字一般可靠，但**金额要逐笔与 `<td>` 对齐再填**，别把银行名当成金额列。

## 3. 结构化 + 万元换元

每笔整理成：`date`（YYYY-MM-DD）、`unit`（客户名，见下方对照）、`kind`（货款/配件款/五金）、`wan`（截图上的万元数）、`form`（电汇/承兑）、`source`（图名）。

单位名统一成台账里已经在用的写法：

| 截图 | 台账写 |
|------|--------|
| 黑龙江伊品生物科技有限公司-货款/配件款 | 黑龙江伊品生物科技有限公司 |
| 舟山华康生物科技有限公司 | 舟山华康生物科技有限公司 |
| 通辽梅花生物科技有限公司 | 通辽梅花 |
| 吉林梅花氨基酸有限责任公司 | 吉林梅花 |

换算：**万元 × 10000 = 元**（`0.244 万 = 2,440 元`）。脚本用 Decimal 算，不要手算浮点。
把整理结果写成 `records.json`：

```json
{
  "target": "D:\\YeslipW\\021-Daily\\0-Management\\3_Income.xlsx",
  "sheet": "2026国华收款",
  "dedupe_days": 30,
  "records": [
    {"date": "2026-11-25", "unit": "吉林梅花氨基酸有限责任公司", "kind": "五金",
     "wan": 0.244, "form": "电汇", "source": "img4_x6.png"}
  ]
}
```

## 4. 查重（必须先做，按 30 天窗口）

```powershell
python C:\Users\yesli\.agents\skills\yeslip-finance-income-entry\scripts\income_append.py --records "records.json" --check
```

口径（主人 2026-12-14 定，别自己放宽或收紧）：

- **同一客户 + 同一金额 + 日期相差 ≤ 30 天 → 算重复，跳过**（不要求同一天；月初录一次、月中又来同一笔，就是重复）。
- **相差超过 30 天 → 不算重复，照常录入**，但在报告里点一句"30 天外同客户同金额"，让用户自己确认是不是退回后重付。
- 他单位同金额只提示，不影响录入。
- 客户按关键词配对（伊品/华康/通辽梅花/吉林梅花/阜丰/嘉吉/益海），不要求全称一致。
- 窗口可用 records.json 里的 `"dedupe_days": 30` 改；默认就是 30，不要改，除非主人明确要求。

## 5. 写入

```powershell
python ...\income_append.py --records "records.json" --apply
```

脚本自动做这几件事，不要绕开它手工写：

1. 复制一份 `3_Income.bak-<时间戳>.xlsx` 备份；
2. 序号接着表里最大序号往下排，日期写成日期值，金额 `#,##0.00`，边框/字体复制上一行；
3. 备注列写 `摘要；截图 X 万`，方便日后对回原图；
4. 保存后用本机 Excel 重算（否则 openpyxl 会把 C 列 `=0.63*60000` 这类公式的缓存值写没）；
5. 校验：前 N 行历史值逐格不变、新行金额/单位正确、工作表数量不变；不通过就打印备份路径并退出。

写之前一定要先 `--check` 看一遍计划；写入即改账本，不重跑第二次 `--apply`（第二次会被查重拦住，这是设计如此）。

## 6. 报告

回复只讲这些：录了几笔、合计多少元、查重结论（跳过哪些、提醒哪些）、备份文件名。
按客户汇总金额比逐条列更省读者时间，例如："通辽梅花 4 笔共 9,750 元……"。
账本原地更新，**不往桌面放副本**。

## 坑与规则

- 表格里存在公式单元格（C19/C20/C38 等），读值必须用 `data_only=True`，否则拿到 `=0.63*60000` 字符串。
- openpyxl 保存会丢公式缓存值 → 必须 Excel 重算；`--no-recalc` 只在本机没装 Excel 时用，并在报告里说明。
- 付款单位不要自造简称，跟台账已有的走；新客户首次录入用银行全称。
- 金额对不上、同一笔出现两次不同金额、截图看不清数字 → 停下问用户，不要猜。
- 用户自己会在 Excel 里改这个表（比如给某行补备注），下次录入前重新读盘，别用记忆里的数据。
