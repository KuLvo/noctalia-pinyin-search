#!/usr/bin/env python3
import configparser
import json
import locale
import os
import sys
from pathlib import Path

try:
    from pypinyin import lazy_pinyin, Style
except Exception:
    lazy_pinyin = None
    Style = None


APP_DIRS = [
    os.path.expanduser("~/.local/share/applications"),
    "/usr/local/share/applications",
    "/usr/share/applications",
]


def desktop_id_from_path(path: str, app_dir: str) -> str:
    rel = os.path.relpath(path, app_dir)
    if rel.endswith(".desktop"):
        rel = rel[:-8]
    return rel.replace("/", "-")


def get_locale_candidates():
    lang, _ = locale.getdefaultlocale()
    candidates = []
    if lang:
        candidates.append(lang)
        if "_" in lang:
            candidates.append(lang.split("_", 1)[0])
    candidates.extend(["zh_CN", "zh_TW", "zh_HK", "en_US", "en"])
    seen = set()
    out = []
    for x in candidates:
        if x and x not in seen:
            seen.add(x)
            out.append(x)
    return out


LOCALE_CANDIDATES = get_locale_candidates()


def localized_value(section, key):
    for loc in LOCALE_CANDIDATES:
        lk = f"{key}[{loc}]"
        if lk in section and section.get(lk, "").strip():
            return section.get(lk, "").strip()
    return section.get(key, "").strip()


def to_pinyin_fields(text: str):
    text = (text or "").strip()
    if not text:
        return "", ""

    if not lazy_pinyin:
        return "", ""

    try:
        full = "".join(lazy_pinyin(text)).lower()
        initials = "".join(lazy_pinyin(text, style=Style.FIRST_LETTER)).lower()
        return full, initials
    except Exception:
        return "", ""


def should_skip(section):
    if section.get("Type", "").strip() != "Application":
        return True

    if section.get("NoDisplay", "").strip().lower() == "true":
        return True

    if section.get("Hidden", "").strip().lower() == "true":
        return True

    if section.get("Terminal", "").strip().lower() == "true":
        return False

    if not section.get("Exec", "").strip():
        return True

    if not localized_value(section, "Name"):
        return True

    return False


def parse_keywords(section):
    raw = localized_value(section, "Keywords")
    if not raw:
        return []
    return [x.strip() for x in raw.split(";") if x.strip()]


def parse_desktop_file(path: str, app_dir: str):
    cp = configparser.ConfigParser(interpolation=None, strict=False)
    cp.optionxform = str

    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            cp.read_file(f)
    except Exception:
        return None

    if "Desktop Entry" not in cp:
        return None

    section = cp["Desktop Entry"]
    if should_skip(section):
        return None

    name = localized_value(section, "Name")
    comment = localized_value(section, "Comment")
    generic_name = localized_value(section, "GenericName")
    keywords = parse_keywords(section)
    icon = section.get("Icon", "").strip()
    exec_cmd = section.get("Exec", "").strip()

    pinyin_name, initials_name = to_pinyin_fields(name)
    pinyin_comment, initials_comment = to_pinyin_fields(comment)
    pinyin_generic, initials_generic = to_pinyin_fields(generic_name)

    pinyin = " ".join(x for x in [pinyin_name, pinyin_comment, pinyin_generic] if x).strip()
    initials = " ".join(x for x in [initials_name, initials_comment, initials_generic] if x).strip()

    return {
        "desktopId": desktop_id_from_path(path, app_dir),
        "name": name,
        "comment": comment or generic_name or "",
        "keywords": keywords,
        "icon": icon,
        "exec": exec_cmd,
        "pinyin": pinyin,
        "initials": initials,
    }


def main():
    results = []
    seen = set()

    # 用户目录优先，后面的系统目录如果 desktopId 重复就跳过
    for app_dir in APP_DIRS:
        if not os.path.isdir(app_dir):
            continue

        for root, _, files in os.walk(app_dir):
            for fn in files:
                if not fn.endswith(".desktop"):
                    continue

                path = os.path.join(root, fn)
                item = parse_desktop_file(path, app_dir)
                if not item:
                    continue

                did = item["desktopId"]
                if did in seen:
                    continue

                seen.add(did)
                results.append(item)

    results.sort(key=lambda x: (x.get("name") or "").lower())
    json.dump(results, sys.stdout, ensure_ascii=False)


if __name__ == "__main__":
    main()
