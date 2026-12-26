"""Checks relative Markdown links and heading anchors across tracked Markdown files."""
import functools
import posixpath
import re
import subprocess
import sys
import urllib.parse
from pathlib import Path

ROOT = Path.cwd()
TRACKED = {
    p for p in subprocess.run(
        ["git", "ls-files", "-z"],
        capture_output=True, text=True, encoding="utf-8", check=True,
    ).stdout.split("\0") if p
}
MD_FILES = sorted(p for p in TRACKED if p.endswith(".md"))
SCHEME_RE = re.compile(r"(?i)(?:[a-z][a-z0-9+.-]*:|//)")


def strip_fences(text: str) -> str:
    out, in_fence, fence_ch, fence_len = [], False, "", 0
    for line in text.splitlines(keepends=True):
        m = re.match(r"^ {0,3}(`{3,}|~{3,})", line)
        if not in_fence:
            if m:
                in_fence, fence_ch, fence_len = True, m.group(1)[0], len(m.group(1))
                out.append("\n")
            else:
                out.append(line)
        else:
            if re.match(rf"^ {{0,3}}{re.escape(fence_ch)}{{{fence_len},}}[ \t]*\r?\n?$", line):
                in_fence = False
            out.append("\n")
    return "".join(out)


@functools.lru_cache(maxsize=None)
def anchors(rel_path: str) -> set:
    text = strip_fences((ROOT / rel_path).read_text(encoding="utf-8", errors="replace"))
    found, counts = set(), {}
    for raw in re.findall(r"^#{1,6}\s+(.+?)(?:\s+#+)?\s*$", text, re.M):
        clean = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", raw)
        slug = re.sub(r"[^\w\- ]", "", clean.strip().replace("İ", "i").lower()).replace(" ", "-")
        n = counts.get(slug, 0)
        counts[slug] = n + 1
        found.add(slug if n == 0 else f"{slug}-{n}")
    return found


def extract_links(text: str) -> list:
    clean = strip_fences(text)
    clean = re.sub(r"`[^`\n]+`", "code", clean)
    links = []
    for m in re.finditer(r"\]\(\s*(?:<([^>\n]+)>|([^)\s]+))(?:\s+(?:\"[^\"]*\"|'[^']*'|\([^)]*\)))?\s*\)", clean):
        links.append(m.group(1) or m.group(2))
    for m in re.finditer(r"^\[[^\]]+\]:\s*(?:<([^>\n]+)>|(\S+))", clean, re.M):
        links.append(m.group(1) or m.group(2))
    return links


broken = []
for rel in MD_FILES:
    text = (ROOT / rel).read_text(encoding="utf-8", errors="replace")
    parent = posixpath.dirname(rel)
    for link in extract_links(text):
        if not link or SCHEME_RE.match(link):
            continue
        base, _, anchor = link.partition("#")
        base, _, _ = base.partition("?")
        target = urllib.parse.unquote(base)
        if target:
            if target.startswith("/") or "\\" in target:
                broken.append(f"{rel}: {link}")
                continue
            resolved = posixpath.normpath(posixpath.join(parent, target)) if parent else posixpath.normpath(target)
            if resolved.startswith("..") or resolved == ".":
                broken.append(f"{rel}: {link}")
                continue
            if resolved not in TRACKED:
                if not any(t.startswith(resolved.rstrip("/") + "/") for t in TRACKED):
                    broken.append(f"{rel}: {link}")
                continue
        else:
            resolved = rel
        if anchor and resolved.endswith(".md"):
            anc = urllib.parse.unquote(anchor).replace("İ", "i").lower()
            if anc not in anchors(resolved):
                broken.append(f"{rel}: {link} (heading not found)")

print("\n".join(broken) if broken else f"{len(MD_FILES)} Markdown files, all links work.")
sys.exit(1 if broken else 0)
