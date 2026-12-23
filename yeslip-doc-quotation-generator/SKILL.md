---
name: yeslip-doc-quotation-generator
description: Generate professional Chinese quotation documents (报价单) for Beijing GuoHua or Nantong Hope. Use whenever the user asks for a quotation, 报价单, 报价, price quote, quote document, or needs to turn a contract/screenshot into a formatted Word quotation. Also use whenever a 梅花 (Meihua) inquiry sheet (询价单 xlsx) appears — price it against the 梅花年度合同 attachment price list and generate the quotation.
---

# Quotation Generator

Generate formatted quotation documents for two company versions: **北京国华** and **南通厚普**.

## Supported Outputs

| Format | Supported | Default |
|--------|-----------|---------|
| DOCX | Yes | Default |
| PDF | No | Usually not needed; PDF is only used internally for layout verification |

## Workflow

### Step 1: Identify the Company Version

- **北京国华 / 国华** -> Use template: `C:/Users/yesli/Desktop/2026项目/260426进行中/260402段王报价单99000/国华/260402报价单模板段王-国华.docx`
- **南通厚普 / 厚普** -> Use template: `C:/Users/yesli/Desktop/2026项目/260426进行中/260402段王报价单99000/厚普/260402报价单模板段王-厚普.docx`

If the user does not specify a company, ask which one to use. Do not guess. (Exception: in auto-permission mode where asking is forbidden, fall back to the project default **北京国华** per the user's AGENTS.md rule 2, and state this assumption in the reply.)

If the template file is missing, fall back to the **Layout Rules** below and build a clean single-page table from scratch.

### Step 2: Extract Data

Read the source(s) the user provides (contract `.doc`/`.docx`, screenshot `.png`/`.jpg`, Excel, chat text). Extract:

- Customer name (收件单位 / 客户名)
- Contact person / phone / fax if available
- Date (use current date if not provided): `YYYY年MM月DD日`
- Subject line (e.g. `YT35-2-2-2 跳汰机配件报价`)
- Product items: name, model/spec, unit, quantity, unit price, remarks
- Term mappings the user gives (e.g. "分阀叶片就是风门总成")
- Tax / freight / payment terms if stated

If the source is an old `.doc` file, use Word COM (`win32com.client`) or `antiword` to extract text/tables. Prefer Word COM when available because it preserves Chinese characters correctly.

### Step 3: Generate the Document

**Preferred approach: modify the company template.**

1. Open the template with `python-docx`.
2. Update the info table:
   - 收件单位 / 发件单位
   - 收件人 / 电话
   - 电话 / 传真
   - 传真 / 页数 (usually `1`)
   - 关于 / 日期
3. Update the greeting line if needed.
4. Replace/extend the item rows:
   - Clone an existing item row (`copy.deepcopy(row._tr)` and insert before the total row).
   - Fill each cell: 序号, 产品名称, 规格型号, 单位, 数量, 单价, 金额, 备注.
5. Update the total row: 金额 = sum of all item 金额.
6. Update the note paragraph at the bottom with tax/freight/payment/validity terms.

**Formatting rules:**

- **Font: 全文统一宋体**（用户确认偏好，2026-11 起）。标题/公司名等大字号元素沿用模板原有字号，只统一字体名。
- Format **all monetary values** with thousands separators and two decimals (e.g. `12,000.00`).
- Keep numbers right-aligned or centered per the template.
- Do not insert any logo.
- Respect the template's existing borders, table structure and column widths.

### Font Handling (Mandatory — 字体问题是最容易翻车的地方)

1. **任何新建或改写的 run 都必须显式设置 eastAsia 字体**，否则中文会回退到文档主题字体（等线/DengXian），与数字的西文字体不一致，PDF 预览和 Word 里看起来"有的字是宋体有的不是"。一律用这个 helper：

   ```python
   from docx.oxml.ns import qn

   def set_run_font(run, name='宋体', size=None, bold=None):
       run.font.name = name
       rPr = run._element.get_or_add_rPr()
       rFonts = rPr.find(qn('w:rFonts'))
       if rFonts is None:
           rFonts = rPr.makeelement(qn('w:rFonts'), {})
           rPr.insert(0, rFonts)
       for attr in ('w:ascii', 'w:hAnsi', 'w:eastAsia', 'w:cs'):
           rFonts.set(qn(attr), name)
       if size is not None:
           run.font.size = Pt(size)
       if bold is not None:
           run.font.bold = bold
   ```

2. **替换单元格文本必须清掉全部 run 再新增**，禁止 `p.runs[0].text = xxx`（其余 run 残留会导致文字叠影，实际踩坑：合计显示成 `12,565.001`、发件单位变成`北京国华技术有限公司北京国华技术有限公司`）。用 helper：

   ```python
   def set_cell_text(cell, text, font='宋体', size=None):
       for p in cell.paragraphs[1:]:
           p._element.getparent().remove(p._element)
       p = cell.paragraphs[0]
       for r in list(p.runs):
           r._element.getparent().remove(r._element)
       run = p.add_run(text)
       set_run_font(run, font, size)
       return run
   ```

3. **改完全文后做一次字体兜底遍历**（模板原有段落、表格里未被改写的 run 仍是旧字体）：

   ```python
   for p in doc.paragraphs:
       for r in p.runs: set_run_font(r, '宋体')
   for t in doc.tables:
       for row in t.rows:
           for c in row.cells:
               for p in c.paragraphs:
                   for r in p.runs: set_run_font(r, '宋体')
   ```

   注意兜底遍历时不要覆盖已设置的字号（`size=None`），只统一字体名。

### Item Row Conventions

- 克隆模板行用 `copy.deepcopy(row._tr)` 插入到合计行之前；填充列为：序号 | 产品名称 | 规格型号 | 单位 | 数量 | 单价 | 金额 | 备注。
- **克隆的行必须删除继承的 `w:trHeight`**，否则行高过大、十几行的配件表直接溢出成 2 页：

  ```python
  def clear_row_height(row):
      trPr = row._tr.find(qn('w:trPr'))
      if trPr is not None:
          h = trPr.find(qn('w:trHeight'))
          if h is not None:
              trPr.remove(h)
  ```

- **来源是配件订货清单（列：订货号/名称/单位/数量/备注）时：规格型号列填订货号**（如 `YT06-001`），材质/说明放备注列（用户 2026-11-11 确认此版式）。
- 改完条目后顺手重新编号序号列，再更新合计行。

### Step 4: Layout Quality Gate (Mandatory)

Before telling the user the file is ready, verify the layout:

1. Save the DOCX to `D:/Kimi/output/`.
2. Use Word COM to export it to a temporary PDF:
   ```python
   from win32com.client import Dispatch
   app = Dispatch('Word.Application')
   app.Visible = False
   doc = app.Documents.Open(docx_path)
   doc.ExportAsFixedFormat(pdf_path, ExportFormat=17, OpenAfterExport=False)
   doc.Close(False)
   app.Quit()
   ```
3. Render page 1 (and page 2 if it exists) with `fitz` (PyMuPDF):
   ```python
   import fitz
   doc = fitz.open(pdf_path)
   for i in range(doc.page_count):
       doc.load_page(i).get_pixmap(dpi=150).save(f'preview_p{i+1}.png')
   ```
4. Inspect the PNG(s). If you see any of the following, fix the DOCX and re-verify:
   - More than one page for a simple quote.
   - Text wrapping inside narrow columns that breaks the table.
   - Column misalignment, overflow, or huge empty spaces.
   - Inconsistent amount formatting.

To fix overflows, adjust column widths (`table.columns[i].width`), shrink long text (>6 Chinese chars) down to 8pt, or shorten notes/specs.

### Step 5: Deliver

- Save final file to `D:/DaliyWork/报价单_<公司>_<客户简称>.docx`（用户工作目录；`D:/Kimi/output/` 只用于临时 PDF 预览）。
- Copy it to the desktop: `C:/Users/yesli/Desktop/报价单_<公司>_<客户简称>.docx`.
- Verify the desktop copy exists and has the same byte size as the output copy.
- Tell the user the desktop path and the total amount.

## Fallback Layout Rules (if template is missing)

If you cannot use a template, build a single-page A4 DOCX with:

- Top: company name Chinese (bold+italic, 18pt, centered) and English (italic, 11.5pt, centered).
- Title: three-column borderless table: `[empty] | 报 价 单 (bold 20pt) | 日 期 ：YYYY-MM-DD`.
- A single 8-column table: 序号 | 名称 | 型号/规格 | 单位 | 数量 | 单价(元) | 总价(元) | 备注.
- Info rows, greeting, data rows, total row, notes — all inside the same table.
- All cells solid black borders.
- Row heights compact enough to fit one page.

## Critical Pitfalls to Avoid

- **Never set `w:gridCol w:w` or `w:trHeight w:val` in EMU manually.** Use python-docx properties (`column.width = Cm(x)`, `row.height = Cm(x)`, `row.height_rule = ...`) which convert to the correct Word units.
- **Do not build from scratch when a template exists.** The template already has the company format, fonts, and margins.
- **Do not skip the PDF preview.** Visual inspection catches layout problems that text extraction cannot.
- **Do not deliver until the file is on the desktop** per project rules.
- **Word COM 导出 PDF 前，先删除同名旧 PDF 并确认没有残留的 WINWORD 进程**，否则 `ExportAsFixedFormat` 报"无法保存此文件，因为它为只读文件"（实际踩坑）。排查顺序：删旧 PDF → `tasklist | grep WINWORD` → 必要时 `taskkill //F //IM WINWORD.EXE` → 重试。
- **修改已交付过的 docx 后，桌面副本必须重新覆盖并比对字节数**，不要只更新一处。

## Example Notes Block

Use terms consistent with the source contract. Common defaults:

- `含13%增值税专用发票，含运费。`
- `付款方式：预付30%，余款70%发货前付清。`
- `本报价单有效期30天。`

If the source contract uses different terms, use those instead.

## 梅花集团报价流程 (Meihua inquiry + annual contract)

Use this dedicated flow whenever the source is a 梅花询价单 xlsx (filename like `...询价单.xlsx`, sheet named `<基地>-订单`) plus the 梅花年度合同 PDF. The quoting company is always **北京国华** (乙方 of the annual contract).

### Inputs

- **询价单 xlsx**: header rows give 需方 (吉林梅花/新疆梅花/通辽梅花), 询价单位 `梅花集团采购部`, 询价联系人 `田帅鹏 18031609705`. The item table columns are: `序号 | 五金编码 | 名称型号 | 数量 | 单位 | 单价 | 金额 | 使用部门 | 备注 | 基地 | 货期 | 运输方式`. 单价/金额 are blank — they must come from the annual contract.
- **年度合同 PDF**: the user usually passes the path; otherwise look in `D:/YeslipW/021-Daily/1-Contract/` for the latest `梅花*年度合同.pdf`. **It is a scanned PDF with no text layer** — `page.get_text()` returns empty. Render every page to PNG at 200 dpi with `fitz` and read the images visually.

### Pricing: match against 附件1 定标清单

The contract's last pages hold `附件1 定标清单` with columns: `序号 | 执行基地 | 物料代码 | 长描述 | 单位 | 含税含运费单价 | 品牌 | 货期 | 质保期 | 备注`.

- Match each inquiry item by code: 询价单 **五金编码** = 清单 **物料代码**. Do not match by name alone — names can differ slightly.
- Take **含税含运费单价** as the unit price.
- Split the inquiry's 名称型号 at `\`: part before it is 产品名称, part after is 规格型号 with the trailing brand word `国华` dropped (e.g. `跳汰机畚斗\YSD02-002 316L 国华` → 名称 `跳汰机畚斗`, 规格 `YSD02-002 316L`).

### Fixed field values

- 收件单位：`梅花集团采购部`；收件人：`田帅鹏`；电话：`18031609705`
- 关于：`跳汰机配件报价` (or adapt to the actual items)
- Note paragraph (replaces the template's `注：本报价未税含运费。`), derived from contract clauses 5.5/6.2/6.3 and 附件1:

  `注：本报价含13%增值税专用发票，含运费；付款方式：货到验收合格后付款（电汇50%，银行承兑50%）；货期30天，质保期12个月；本报价有效期30天。`

  If a newer annual contract changes these terms, follow the newer contract.

Everything else (template, generation, layout gate, delivery) follows the standard workflow above.
