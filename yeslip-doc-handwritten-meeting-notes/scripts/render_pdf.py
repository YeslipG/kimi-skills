"""Render a PDF to per-page PNGs at 4x zoom for handwriting transcription.

Usage: python render_pdf.py <input.pdf> <output_dir> [zoom]
"""
import sys
from pathlib import Path

import fitz


def main() -> None:
    if len(sys.argv) < 3:
        raise SystemExit("usage: python render_pdf.py <input.pdf> <output_dir> [zoom]")
    pdf_path = Path(sys.argv[1])
    out_dir = Path(sys.argv[2])
    zoom = float(sys.argv[3]) if len(sys.argv) > 3 else 4.0
    out_dir.mkdir(parents=True, exist_ok=True)
    doc = fitz.open(pdf_path)
    for i, page in enumerate(doc, start=1):
        pix = page.get_pixmap(matrix=fitz.Matrix(zoom, zoom))
        out = out_dir / f"page_{i:02d}.png"
        pix.save(out)
        print(f"{out}  {pix.width}x{pix.height}")
    print(f"done: {len(doc)} pages")


if __name__ == "__main__":
    main()
