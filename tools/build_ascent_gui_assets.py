#!/usr/bin/env python3
"""Build the fixed kOS ascent chart and its two small image markers."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "Script/Libraries/gui_images"


def build():
    for name, color in (("window", "#242a2f"), ("panel", "#171d21"),
                        ("track", "#46525c"), ("fill", "#7bd7f2")):
        Image.new("RGB", (2, 2), color).save(DEST / f"ascent_{name}.png")
    chart = Image.new("RGB", (640, 230), "#171d21")
    draw = ImageDraw.Draw(chart)
    font = ImageFont.load_default()
    ink, grid = "#c4cfd6", "#46525c"
    for height in (0, 10, 20, 30):
        y = 192 - 168 * height / 30
        draw.line((52, y, 620, y), fill=grid)
        draw.text((40, y), str(height), font=font, fill=ink, anchor="rm")
    for speed in (0, 300, 600, 900, 1200, 1500, 1800):
        x = 52 + 568 * speed / 1800
        draw.line((x, 24, x, 192), fill=grid)
        draw.text((x, 205), str(speed), font=font, fill=ink, anchor="mm")
    draw.text((52, 5), "ALTITUDE ASL (km)", font=font, fill=ink)
    draw.text((620, 219), "AIRSPEED (m/s)", font=font, fill=ink, anchor="rt")
    chart.save(DEST / "ascent_climb.png")
    for name, color in (("vehicle", "#7bd7f2"), ("target", "#c7a8ee")):
        marker = Image.new("RGBA", (12, 12))
        pen = ImageDraw.Draw(marker)
        if name == "vehicle":
            pen.ellipse((2, 2, 10, 10), fill=color)
        else:
            pen.line((1, 6, 11, 6), fill=color, width=2)
            pen.line((6, 1, 6, 11), fill=color, width=2)
        marker.save(DEST / f"ascent_{name}.png")
    for name, color in (("v1", "#c7a8ee"), ("vr", "#e5ebef")):
        tick = Image.new("RGBA", (12, 12))
        ImageDraw.Draw(tick).line((6, 0, 6, 11), fill=color, width=2)
        tick.save(DEST / f"ascent_{name}_tick.png")
    # Recovery marks are symbols in a measured runway frame, not a trajectory.
    for name in ("runway", "handoff", "path_dot"):
        marker = Image.new("RGBA", (12, 12))
        pen = ImageDraw.Draw(marker)
        if name == "runway":
            pen.rectangle((0, 3, 11, 8), outline="#f3c77c", width=1)
        elif name == "handoff":
            pen.polygon(((6, 0), (11, 6), (6, 11), (0, 6)), outline="#f3c77c")
        else:
            pen.ellipse((4, 4, 7, 7), fill="#7bd7f2")
        marker.save(DEST / f"ascent_{name}.png")


if __name__ == "__main__":
    build()
