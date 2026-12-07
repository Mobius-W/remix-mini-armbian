#!/usr/bin/env python3
"""Lint a .dts for the mistakes dtc only reports deep inside a kernel build.

Rules (cheap, no dtc needed):
  1. Properties must precede subnodes inside a node block
     (dtc: "Properties must precede subnodes", run 47836371940).
  2. Braces must balance.
  3. No tabs/space mix on indentation only? -- skipped, dtc tolerates it.

Usage: lint_dts.py <file.dts>
Exit 0 = clean, 1 = problems (printed as file:line: message).
"""
import re
import sys

NODE_RE = re.compile(r"^\s*(?:[A-Za-z0-9_,.\-]+:\s*)?[A-Za-z0-9_,.@+\-]+\s*\{")
PROP_RE = re.compile(r"^\s*[A-Za-z0-9_,.\-+#]+\s*=")


def strip_comments(text):
    out = []
    i = 0
    in_block = False
    in_line = False
    in_str = False
    while i < len(text):
        ch = text[i]
        nxt = text[i + 1] if i + 1 < len(text) else ""
        if in_block:
            if ch == "*" and nxt == "/":
                in_block = False
                i += 2
                out.append("  ")
                continue
            out.append("\n" if ch == "\n" else " ")
            i += 1
            continue
        if in_line:
            if ch == "\n":
                in_line = False
                out.append("\n")
            else:
                out.append(" ")
            i += 1
            continue
        if in_str:
            out.append(ch)
            if ch == "\\":
                out.append(nxt)
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == "/" and nxt == "*":
            in_block = True
            i += 2
            out.append("  ")
            continue
        if ch == "/" and nxt == "/":
            in_line = True
            i += 2
            out.append("  ")
            continue
        if ch == '"':
            in_str = True
        out.append(ch)
        i += 1
    return "".join(out)


def main():
    path = sys.argv[1]
    raw = open(path, encoding="utf-8", errors="replace").read()
    text = strip_comments(raw)
    problems = []

    depth = 0
    prop_after_node = {}
    for lineno, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if not stripped:
            continue
        if stripped.startswith("}"):
            for d in list(prop_after_node):
                if d >= depth:
                    prop_after_node.pop(d, None)
            depth -= stripped.count("}") - stripped.count("{")
            continue
        if NODE_RE.match(line):
            prop_after_node[depth] = True
            depth += 1
            continue
        if PROP_RE.match(line) and prop_after_node.get(depth):
            problems.append(
                f"{path}:{lineno}: property after subnode in this block "
                f'("Properties must precede subnodes")'
            )
        depth += line.count("{") - line.count("}")

    if depth != 0:
        problems.append(f"{path}: unbalanced braces, depth ends at {depth}")

    for p in problems:
        print(p)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
