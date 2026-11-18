#!/usr/bin/env python3
"""Sinh web/changelog.json từ CHANGELOG.md (nguồn duy nhất) cho phần "Lịch sử
thay đổi" theo từng nền tảng trên trang chủ.

Chạy: python3 web/tools/gen-changelog.py
(Deploy cũng chạy bước này trong deploy/vifastkey_web/deploy-jp.sh.)
"""

from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "CHANGELOG.md"
TARGET = ROOT / "web" / "changelog.json"

# Tiêu đề mục trong CHANGELOG -> nền tảng hiển thị.
# "all" = mọi nền tảng (kiến trúc, engine, hạ tầng...).
SECTION_PLATFORMS = {
    "windows": ["windows"],
    "desktop": ["windows"],
    "desktop ui": ["windows"],
    "windows prototype / tsf": ["windows"],
    "macos": ["macos"],
    "macos adapter": ["macos"],
    "linux": ["linux"],
    "linux ibus adapter": ["linux"],
    "linux fcitx5 adapter": ["linux"],
    "fcitx5 nâng cao": ["linux"],
    "android": ["android"],
    "android full keyboard": ["android"],
    "android / ios": ["android", "ios"],
    "ios": ["ios"],
    "chrome extension": ["extension"],
    "extension": ["extension"],
    "uefi": ["uefi"],
    "cli": ["cli"],
    "web": ["web"],
    "kiến trúc": ["all"],
    "core & engine": ["all"],
    "phát hành": ["all"],
    "hạ tầng": ["all"],
    "nghiên cứu & đối chiếu": ["all"],
}

# Mỗi mục dài dòng trên landing chỉ hiện vài bullet, phần còn lại ghi "còn N mục".
MAX_BULLETS = 8

VERSION_RE = re.compile(r"^##\s+(?P<version>.+?)\s*$")
SECTION_RE = re.compile(r"^###\s+(?P<section>.+?)\s*$")
BULLET_RE = re.compile(r"^[-*]\s+(?P<text>.+?)\s*$")


def clean(text: str) -> str:
    text = re.sub(r"\s+", " ", text).strip()
    return text


def parse() -> list[dict]:
    versions: list[dict] = []
    current: dict | None = None
    section: dict | None = None
    bullet: list[str] | None = None

    for raw in SOURCE.read_text(encoding="utf-8").splitlines():
        line = raw.rstrip()
        if not line.strip():
            bullet = None
            continue

        match = VERSION_RE.match(line)
        if match:
            title = match.group("version").strip()
            label, _, date = title.partition("—")
            current = {
                "version": label.strip(),
                "date": date.strip(),
                "sections": [],
            }
            versions.append(current)
            section = None
            bullet = None
            continue

        if current is None:
            continue

        match = SECTION_RE.match(line)
        if match:
            name = match.group("section").strip()
            section = {
                "name": name,
                "platforms": SECTION_PLATFORMS.get(name.lower(), ["all"]),
                "bullets": [],
            }
            current["sections"].append(section)
            bullet = None
            continue

        match = BULLET_RE.match(line)
        if match and section is not None:
            bullet = [clean(match.group("text"))]
            section["bullets"].append(bullet)
            continue

        if bullet is not None and line.startswith((" ", "\t")):
            bullet[0] = clean(bullet[0] + " " + line)

    # Bỏ bullet rỗng, cắt bớt cho gọn, giữ 3 bản gần nhất.
    for version in versions:
        for item in version["sections"]:
            bullets = [b[0] for b in item["bullets"] if b[0]]
            if len(bullets) > MAX_BULLETS:
                item["more"] = len(bullets) - MAX_BULLETS
                bullets = bullets[:MAX_BULLETS]
            item["bullets"] = bullets
        version["sections"] = [s for s in version["sections"] if s["bullets"]]
    versions = [v for v in versions if v["sections"]][:3]

    return versions


def main() -> None:
    versions = parse()
    payload = {"source": "CHANGELOG.md", "versions": versions}
    TARGET.write_text(
        json.dumps(payload, ensure_ascii=False, indent=1) + "\n", encoding="utf-8"
    )
    total = sum(
        len(section["bullets"])
        for version in versions
        for section in version["sections"]
    )
    print(f"Đã ghi {TARGET.relative_to(ROOT)}: {len(versions)} phiên bản, {total} mục")


if __name__ == "__main__":
    main()
