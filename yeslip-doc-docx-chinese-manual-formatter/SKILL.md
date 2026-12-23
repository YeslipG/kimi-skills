---
name: yeslip-doc-docx-chinese-manual-formatter
description: |
  Use this skill whenever the user wants to format, reformat, typeset, or standardize an existing Word document (.docx) according to Chinese technical manual / instruction manual layout standards.

  Trigger on requests like: "format this docx", "reformat this manual", "apply heading styles", "standardize document layout", "排版这份文档", "重排说明书", "规范文档格式", "规范标题序号", "排版一下", "按这个格式排版", "给这个文档排版", or when the user provides a .docx file and asks for formatting, 排版, 样式调整, 标题层级, 字体设置, 页边距统一, or 表格格式.

  This skill applies heading level numbering, Chinese/Western fonts, paragraph spacing, unified page margins, and black-and-white table formatting for Chinese technical documentation. It preserves the original wording exactly — only numbering, fonts, spacing, and layout are touched.
---

# Word 中文技术手册排版 Skill

## When to use

Use this skill when the user provides an existing `.docx` file (or a path to one) and asks you to format or reformat it according to Chinese technical manual conventions. The skill covers:

- Heading level numbering and styles
- Chinese and Western fonts
- Paragraph spacing before/after headings
- List item numbering for procedures/checklists
- Unified page margins across sections
- Table formatting (alignment, first-row bold, cell margins) — black & white by default

## Formatting Rules

### Heading Numbering

| Level | Style | Example |
|-------|-------|---------|
| Level 1 | Chinese numeral + 顿号 | 一、二、三、… |
| Level 2 | Parenthesized Chinese numeral (full width) | （一）（二）（三）… |
| Level 2 alt | Arabic numeral + period | 1. 2. 3. |
| Level 3 | Arabic numeral + period (item) | 1. 2. 3. |
| Level 4 | Arabic decimal (sub-item) | 1.1  1.2  2.1 |
| List items / steps | Parenthesized numeral | 1)  2)  3) |

Notes on numbering conventions:

- Chinese technical manuals most commonly use 一、 → （一） → 1. → 1.1 for the first four levels. If the source document already uses one consistent scheme, keep it; only normalize what is mixed or broken.
- Brackets for Level 2 are full-width：（一）not (一). If both forms appear, unify to full width.
- Item numbers use `1.` directly followed by text (no space), so that sub-items read naturally as `1.1`, `1.2`. The document must pick ONE style — if `1、` and `1.` are mixed, unify to `1.`.
- Detect duplicate subsection numbers within one section (e.g. two `（三）`) and renumber the later ones.

### Fonts

- **All headings**: 黑体 (Chinese), Times New Roman (Western), **Bold**
- **Body text**: 宋体 (Chinese), Times New Roman (Western)
- **Heading sizes**:
  - Level 1: 三号 (16 pt)
  - Level 2: 小三 (15 pt)
  - Level 3: 四号 (14 pt)
  - Level 4: 四号 (14 pt) — or follow document convention
- **Font color**: "文字 1" (default text color, usually black)

### Paragraph Spacing

| Level | Space Before | Space After |
|-------|--------------|-------------|
| Level 1 | 18 pt | 0.5 line |
| Level 2 | 10 pt | 0.5 line |
| Level 3 | 10 pt | 0.5 line |
| Level 4 | 10 pt | 0.5 line |

### Page Setup

- **Unify margins across all sections.** Real-world documents often have 2+ sections with different margins (e.g. cover at defaults, body at 1 cm). Before delivering, check every `doc.sections` entry and set them all to the same values: default 上下 2.54 cm、左右 3.17 cm (Word A4 default), unless the user specifies otherwise.
- After unifying margins, the printable width changes — table widths must be re-checked (see below).

### Table Formatting — black & white by default

- **No background colors or shading unless the user explicitly asks.** Default table style is pure black-and-white (this is a standing user preference).
- First row (header): **bold** only.
- Horizontal alignment: left; vertical alignment: center.
- Cell margins: top = 0.2 cm, left = 0.2 cm.
- **Table width vs. printable width**: after margins change, verify the table's total grid width (sum of `w:gridCol`) does not exceed page width minus left/right margins. If it does, rescale the columns (widen content columns and columns holding model numbers / Latin text so words like `YTQS20` don't break mid-token).
- Table caption (e.g. "表一：…"): centered, bold.

## Content Fidelity (important — user requirement)

Only formatting, numbering, and styles may change. The original wording is never edited:

- Do not rephrase, add, or delete body text.
- Do not convert punctuation (e.g. do not change a half-width `:` to `：` or vice versa) — even when normalizing a number prefix like `1、` → `1.`, keep every following character byte-identical.
- Preserve the author's existing character emphasis (underline, etc.) exactly as found — it is intentional markup, not an error to clean up.
- Fix broken numbering only: missing numbers, duplicate numbers, stray leading dots (e.g. `.4、` → `4.`), lost step numbers in parallel items (re-number as `1) 2) 3)`).

## The Auto-Numbering Trap (learned the hard way)

Before **writing a number into a heading's text**, check whether the paragraph already carries Word **automatic list numbering** (`w:numPr` in `pPr`, often with style `List Paragraph`). If it does, your typed number will stack on top of the auto number and the heading renders as `一、一、主要配置…`.

How to handle:

```python
pPr = p._p.pPr
numPr = pPr.find(qn('w:numPr')) if pPr is not None else None
# Option A (preferred for deterministic output): remove numPr, then write the literal number.
# Option B: keep numPr and do NOT add any literal number — but then the visible number
#           depends on the list definition, so only use this if you verify the rendered result.
```

Apply the same check to every paragraph before rewriting its text.

## Workflow

1. **Read the source document** using `python-docx`. Work on the real file in the user's working directory / Desktop, not the session attachment copy.
2. **Analyze structure**: identify headings, items, sub-items, steps, tables, cover page, sections and their margins.
3. **Unify page margins** across all sections (default 2.54 / 3.17 cm).
4. **Check for auto-numbering** (`w:numPr`) on every paragraph whose text you plan to rewrite.
5. **Apply heading styles** with correct numbering, fonts, sizes, bold, color, and paragraph spacing.
6. **Normalize item numbering**: unify `1、`/`1.` to `1.`, keep decimal sub-items, fix stray dots, renumber duplicate subsections, convert procedure steps to `1) 2) 3)` and restore lost step numbers on parallel items.
7. **Format tables**: bold header row, vertical centering, cell margins; verify total table width fits the (possibly new) printable width and rescale columns if needed; ensure no word breaks mid-token in narrow columns.
8. **Save the output** as a new `.docx` file with a suffix like `_排版`, without overwriting the original. Also save a same-name copy to `C:\Users\yesli\Desktop` (or confirm one is already there).
9. **Verify by rendering**: convert to PDF (LibreOffice `soffice --headless --convert-to pdf`), rasterize the pages, and visually inspect every page for margin consistency, heading levels, table layout, and broken words. Fix what you find and re-render.
10. **Report** the output path, a summary of changes, and any source-content issues left untouched (e.g. unbalanced brackets in the original) so the user can decide.

## Bundled Script

Use the bundled Python script at `scripts/format_docx.py` for deterministic formatting:

```bash
python scripts/format_docx.py <input.docx> <output.docx>
```

The script performs the core formatting automatically (fonts, heading styles, item numbering, unified margins, table pass). After running it, inspect the output and make manual adjustments for edge cases — then always run the PDF verification step above.

## Edge Cases

- If a heading is missing its numbering (e.g. "结构和组成"), infer the correct decimal prefix from the surrounding headings — after checking for `w:numPr`.
- If a paragraph contains multiple numbered steps (e.g. "4.1 …；4.2 …"), split it into separate paragraphs and renumber.
- If lettered list items (a, b, c, d) appear, convert them to `a) b) c) d)` and ensure continuity.
- If parallel items lost their numbers and only stray leading dots remain (e.g. ".采用气动…"), detect the run of sibling items and renumber `1) 2) 3) …`.
- If two subsections share one number (e.g. two `（三）` under the same 一、section), renumber the later one to the next available number.
- Preserve cover pages, table of contents, headers, footers, and version information without reformatting unless explicitly requested.
- Multi-section documents: unify margins first; the printable width change may require rescaling table column widths afterwards.
- Do not alter document content — only formatting, numbering, and styles (see Content Fidelity).
