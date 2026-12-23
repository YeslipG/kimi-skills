#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""按 bbox 从页面图裁切可疑区域并放大，供视觉模型复核单个字段。

典型用法（bbox 来自 somark_ocr.py 生成的 *.blocks.json）：

  python crop_region.py -i page-01.png -b 54,85,571,140 -o row-02.png -s 3
  python crop_region.py -i page-01.png -b 364,25,640,87 -o title.png -s 4 --gray --sharpen

注意：somark_ocr.py 默认把 PDF 以 4 倍渲染成 PNG 再送 SoMark，
所以 blocks.json 里的 bbox 与 pages/<stem>/page-01.png 像素坐标一一对应，可直接裁。
若 bbox 来自「整篇 PDF 一次提交」的结果，坐标是 SoMark 自己的页面尺寸，
需要按 本地PNG宽/page_size.w 缩放后再裁（脚本传 --ref-size 自动换算）。
"""

from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image, ImageEnhance, ImageFilter


def parse_box(text: str) -> tuple[int, int, int, int]:
    parts = [p.strip() for p in text.replace("，", ",").split(",")]
    if len(parts) != 4:
        raise argparse.ArgumentTypeError("bbox 格式应为 x0,y0,x1,y1")
    try:
        values = [int(round(float(p))) for p in parts]
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"bbox 必须是数字: {text}") from exc
    x0, y0, x1, y1 = values
    if x1 <= x0 or y1 <= y0:
        raise argparse.ArgumentTypeError(f"bbox 左上角应小于右下角: {text}")
    return x0, y0, x1, y1


def main() -> int:
    parser = argparse.ArgumentParser(description="裁切 + 放大手写区域")
    parser.add_argument("-i", "--image", required=True, help="页面图路径")
    parser.add_argument("-b", "--box", required=True, type=parse_box, help="x0,y0,x1,y1")
    parser.add_argument("-o", "--output", required=True, help="输出图片路径")
    parser.add_argument("-s", "--scale", type=float, default=3.0, help="放大倍数，默认 3")
    parser.add_argument("--pad", type=int, default=8, help="四周留白像素，默认 8")
    parser.add_argument("--ref-size", type=str, default="", help="bbox 所属页面尺寸 w,h（不传则按原图）")
    parser.add_argument("--gray", action="store_true", help="转灰度")
    parser.add_argument("--sharpen", action="store_true", help="锐化")
    parser.add_argument("--contrast", type=float, default=1.0, help="对比度倍数，如 1.4")
    args = parser.parse_args()

    source = Path(args.image)
    if not source.exists():
        print(f"错误：图片不存在 {source}")
        return 2

    image = Image.open(source)
    if image.mode not in ("RGB", "L"):
        image = image.convert("RGB")

    x0, y0, x1, y1 = args.box
    if args.ref_size:
        try:
            ref_w, ref_h = (float(v) for v in args.ref_size.replace("，", ",").split(","))
        except ValueError:
            print("错误：--ref-size 格式应为 w,h")
            return 2
        if ref_w > 0 and ref_h > 0:
            fx, fy = image.width / ref_w, image.height / ref_h
            x0, y0, x1, y1 = (int(round(v * f)) for v, f in ((x0, fx), (y0, fy), (x1, fx), (y1, fy)))

    x0 = max(0, x0 - args.pad)
    y0 = max(0, y0 - args.pad)
    x1 = min(image.width, x1 + args.pad)
    y1 = min(image.height, y1 + args.pad)

    crop = image.crop((x0, y0, x1, y1))
    if args.scale and args.scale != 1:
        crop = crop.resize(
            (max(1, int(crop.width * args.scale)), max(1, int(crop.height * args.scale))),
            Image.LANCZOS,
        )
    if args.gray:
        crop = crop.convert("L")
    if args.contrast and args.contrast != 1.0:
        crop = ImageEnhance.Contrast(crop).enhance(args.contrast)
    if args.sharpen:
        crop = crop.filter(ImageFilter.SHARPEN)

    target = Path(args.output)
    target.parent.mkdir(parents=True, exist_ok=True)
    crop.save(target)
    print(f"已保存 {target}  ({crop.width}x{crop.height})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
