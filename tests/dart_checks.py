#!/usr/bin/env python3
"""Cheap static checks for the Dart code (no Flutter needed):
1. every message key used in the app exists in the English text list;
2. every private function that is called is defined in the same file;
3. every Class.method(...) call on one of our own classes points at a method that exists."""
import os, re, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
files = {}
for d, _, fs in os.walk(os.path.join(ROOT, "lib")):
    for f in fs:
        if f.endswith(".dart"): files[os.path.join(d, f)] = open(os.path.join(d, f)).read()
problems = []

# 1. message keys
S = files[os.path.join(ROOT, "lib/core/strings.dart")]
en = set(re.findall(r"'([a-z0-9_]+)':\s*'", S[S.index("_en = {"):S.index("_lg = {")]))
for p, s in files.items():
    for m in re.finditer(r"(?<![A-Za-z0-9_])(?:tr|t)\('([a-z][a-z0-9_]*)'", s):
        if m.group(1) not in en: problems.append(f"missing text key '{m.group(1)}' in {os.path.relpath(p, ROOT)}")

# 2. private functions
TYPE = r"(?:void\??|bool\??|int\??|double\??|num\??|String\??|dynamic|Object\??|Future(?:<[^;{}()]*?>)?|Widget|Stream<[^>]*>|List<[^;{}()]*?>|Map<[^;{}()]*?>|Set<[^;{}()]*?>|[A-Z][A-Za-z0-9_]*(?:<[^;{}()]*?>)?\??)"
for p, s in files.items():
    code = re.sub(r"//.*", "", s)
    for name in sorted(set(re.findall(r"(?<![\w.$])(_[A-Za-z][A-Za-z0-9_]*)\s*\(", code))):
        decl = re.search(r"\b" + TYPE + r"\s+" + re.escape(name) + r"\b", code) or re.search(r"\bget\s+" + re.escape(name), code) \
            or re.search(r"\b" + re.escape(name) + r"\s*=", code) or re.search(r"\bclass\s+" + re.escape(name) + r"\b", code) \
            or re.search(r"\b(?:const\s+)?" + re.escape(name) + r"\s*\([^)]*\)\s*(?:;|:)", code)  # constructors
        if not decl: problems.append(f"'{name}' is called but never defined in {os.path.relpath(p, ROOT)}")

# 3. static calls on our own classes
cls = {}
for p, s in files.items():
    for m in re.finditer(r"\b(?:abstract\s+)?class\s+([A-Z][A-Za-z0-9_]*)", s): cls[m.group(1)] = s
for p, s in files.items():
    for m in re.finditer(r"(?<![\w.])([A-Z][A-Za-z0-9_]*)\.([a-z][A-Za-z0-9_]*)\s*\(", re.sub(r"//.*", "", s)):
        c, mem = m.groups()
        if c not in cls: continue
        body = cls[c]
        if not re.search(r"\bstatic\b[^;]*?\b" + mem + r"\s*(?:\(|<)", body) and not re.search(r"\b" + c + r"\." + mem + r"\s*\(", body.split("class " + c, 1)[-1].split("\nclass ", 1)[0]) and not re.search(r"\bfactory\s+" + c + r"\." + mem, body):
            problems.append(f"{c}.{mem}() is called in {os.path.relpath(p, ROOT)} but {c} has no such static method")
print("\n".join(sorted(set(problems))) or "dart checks: clean")
sys.exit(1 if problems else 0)
