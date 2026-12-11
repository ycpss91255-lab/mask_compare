import ast
import io
import os
import re
import subprocess
import sys
import tokenize

EXCLUDED_PREFIXES = (".base/",)
EXCLUDED_FILES = {"Cargo.lock"}

DIRECTIVES = [
    re.compile(r"#\s*shellcheck(\s+[\w-]+=\S+)+\s*"),
    re.compile(r"#\s*hadolint\s+ignore=\S+\s*"),
    re.compile(r"#\s*(syntax|escape|check)=\S+\s*"),
    re.compile(r"#\s*noqa(:\s*\w+(\s*,\s*\w+)*)?\s*"),
    re.compile(r"#\s*type:\s*\S.*"),
    re.compile(r"#\s*-\*-\s*coding[:=]\s*[-\w.]+\s*-\*-\s*"),
    re.compile(r"(#|//|/\*|<!--)\s*SPDX-[\w-]+:.*?(\*/|-->)?\s*"),
    re.compile(r"#\s*managed by template(:[^()]*)?\s*\(do not remove\)\s*"),
    re.compile(r"#\s*arch-literal-lint:\s*allow-(begin|end)\s*"),
]


def is_directive(comment):
    text = comment.strip()
    return any(d.fullmatch(text) for d in DIRECTIVES)


PINNED_USES = re.compile(r"\s*-?\s*uses:\s*\S+@[0-9a-f]{40}\s+")
VERSION_MARK = re.compile(r"#\s*v?\d+(\.\d+)*([-+][\w.]+)?\s*")


def is_pinned_version(code, comment):
    return bool(PINNED_USES.fullmatch(code) and VERSION_MARK.fullmatch(comment.strip()))


def kind_of(path):
    name = os.path.basename(path)
    ext = os.path.splitext(name)[1]
    if ext == ".rs":
        return "rust"
    if ext in (".sh", ".bash", ".bats"):
        return "shell"
    if ext == ".py":
        return "python"
    if name.startswith("Dockerfile"):
        return "docker"
    if ext in (".yaml", ".yml", ".toml", ".repos") or name.startswith("justfile"):
        return "config"
    if name in (".gitignore", ".dockerignore", ".gitattributes"):
        return "config"
    if ext in (".xml", ".msg", ".srv", ".action") or name == "CMakeLists.txt":
        return "markup"
    return None


def tracked_files(root):
    out = subprocess.run(
        ["git", "-c", "safe.directory=*", "-C", root, "ls-files", "-s"],
        check=True, capture_output=True, text=True,
    ).stdout
    files = []
    for entry in out.splitlines():
        meta, path = entry.split("\t", 1)
        if meta.startswith("120000"):
            continue
        if path in EXCLUDED_FILES or path.startswith(EXCLUDED_PREFIXES):
            continue
        files.append(path)
    return files


def scan_rust(text):
    hits = []
    i, n, line = 0, len(text), 1
    ident = re.compile(r"[A-Za-z0-9_]")
    char_lit = re.compile(r"b?'(\\u\{[0-9a-fA-F]+\}|\\x[0-9a-fA-F]{2}|\\.|[^\\'\n])'")
    raw_open = re.compile(r"b?r(#*)\"")
    while i < n:
        c = text[i]
        prev = text[i - 1] if i else ""
        if c == "\n":
            line += 1
            i += 1
        elif text.startswith("//", i):
            end = text.find("\n", i)
            end = n if end < 0 else end
            if not is_directive(text[i:end]):
                hits.append(line)
            i = end
        elif text.startswith("/*", i):
            hits.append(line)
            depth, i = 1, i + 2
            while i < n and depth:
                if text.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif text.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    line += text[i] == "\n"
                    i += 1
        elif c in "br" and not ident.match(prev) and raw_open.match(text, i):
            m = raw_open.match(text, i)
            close = '"' + m.group(1)
            end = text.find(close, m.end())
            end = n if end < 0 else end + len(close)
            line += text.count("\n", i, end)
            i = end
        elif c == '"' or (c == "b" and not ident.match(prev) and text.startswith('b"', i)):
            i = text.index('"', i) + 1
            while i < n and text[i] != '"':
                if text[i] == "\\":
                    i += 1
                line += i < n and text[i] == "\n"
                i += 1
            i += 1
        elif (c == "'" or (c == "b" and not ident.match(prev))) and char_lit.match(text, i):
            i = char_lit.match(text, i).end()
        else:
            i += 1
    return hits


def scan_shell(text):
    hits = []
    lines = text.split("\n")
    heredoc_open = re.compile(r"<<(-?)\s*(['\"]?)([A-Za-z_]\w*)\2")
    stack = []
    pending = []
    idx = 0
    while idx < len(lines):
        row = lines[idx]
        j = 0
        while j < len(row):
            c = row[j]
            top = stack[-1] if stack else None
            if top == "'":
                if c == "'":
                    stack.pop()
                j += 1
                continue
            if c == "\\":
                j += 2
            elif row.startswith("$(", j):
                stack.append("(")
                j += 2
            elif c == "`":
                if top == "`":
                    stack.pop()
                else:
                    stack.append("`")
                j += 1
            elif top == '"':
                if c == '"':
                    stack.pop()
                j += 1
            elif c == "'":
                stack.append("'")
                j += 1
            elif c == '"':
                stack.append('"')
                j += 1
            elif c == "(" and top == "(":
                stack.append("(")
                j += 1
            elif c == ")" and top == "(":
                stack.pop()
                j += 1
            elif row.startswith("${", j):
                depth, j = 1, j + 2
                while j < len(row) and depth:
                    depth += {"{": 1, "}": -1}.get(row[j], 0)
                    j += 1
            elif row.startswith("$#", j):
                j += 2
            elif row.startswith("<<<", j):
                j += 3
            elif row.startswith("<<", j) and heredoc_open.match(row, j):
                m = heredoc_open.match(row, j)
                pending.append((m.group(1) == "-", m.group(3)))
                j = m.end()
            elif c == "#" and (j == 0 or row[j - 1] in " \t;&|()<>"):
                comment = row[j:]
                shebang = idx == 0 and j == 0 and comment.startswith("#!")
                if not shebang and not is_directive(comment):
                    hits.append(idx + 1)
                break
            else:
                j += 1
        idx += 1
        for strip_tabs, word in pending:
            while idx < len(lines):
                body = lines[idx].lstrip("\t") if strip_tabs else lines[idx]
                idx += 1
                if body == word:
                    break
        pending = []
    return hits


def hash_comment_start(row, anywhere):
    quote = None
    j = 0
    while j < len(row):
        c = row[j]
        if quote == '"' and c == "\\":
            j += 1
        elif quote:
            quote = None if c == quote else quote
        elif c in "'\"":
            quote = c
        elif c == "#" and (anywhere or j == 0 or row[j - 1] in " \t"):
            return j
        j += 1
    return -1


def scan_hash(text, line_start_only, anywhere=False):
    hits = []
    for number, row in enumerate(text.split("\n"), 1):
        if line_start_only:
            stripped = row.lstrip()
            start = len(row) - len(stripped) if stripped.startswith("#") else -1
        else:
            start = hash_comment_start(row, anywhere)
        if start < 0:
            continue
        comment = row[start:]
        if number == 1 and start == 0 and comment.startswith("#!"):
            continue
        if is_directive(comment) or is_pinned_version(row[:start], comment):
            continue
        hits.append(number)
    return hits


def scan_python(text):
    hits = []
    for tok in tokenize.generate_tokens(io.StringIO(text).readline):
        if tok.type != tokenize.COMMENT:
            continue
        row = tok.start[0]
        if row == 1 and tok.string.startswith("#!"):
            continue
        if not is_directive(tok.string):
            hits.append(row)
    for node in ast.walk(ast.parse(text)):
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            if ast.get_docstring(node, clean=False) is not None:
                hits.append(node.body[0].lineno)
    return hits


def scan_markup(path, text):
    if path.endswith(".xml"):
        return [text.count("\n", 0, m.start()) + 1 for m in re.finditer(r"<!--", text)]
    return scan_hash(text, line_start_only=False, anywhere=True)


def scan(path, text, kind):
    if kind == "rust":
        return scan_rust(text)
    if kind == "shell":
        return scan_shell(text)
    if kind == "python":
        return scan_python(text)
    if kind == "docker":
        return scan_hash(text, line_start_only=True)
    if kind == "markup":
        return scan_markup(path, text)
    name = os.path.basename(path)
    return scan_hash(text, line_start_only=name.startswith("."))


def read_scope(scope_file):
    with open(scope_file, encoding="utf-8") as handle:
        return [entry.strip().rstrip("/") for entry in handle if entry.strip()]


def in_scope(path, scope):
    return any(path == entry or path.startswith(entry + "/") for entry in scope)


def report(root, paths, wanted):
    for path in sorted(paths):
        kind = kind_of(path)
        if kind is None or wanted not in ("all", kind):
            continue
        with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
            text = handle.read()
        for line in sorted(set(scan(path, text, kind))):
            print(f"{path}:{line}")


def main():
    root, mode = sys.argv[1], sys.argv[2]
    if mode == "--scope":
        scope = read_scope(sys.argv[3])
        report(root, [p for p in tracked_files(root) if in_scope(p, scope)], "all")
    elif mode == "--missing":
        scope = read_scope(sys.argv[3])
        for entry in scope:
            if not os.path.lexists(os.path.join(root, entry)):
                print(entry)
    else:
        report(root, sys.argv[3:], mode)


if __name__ == "__main__":
    main()
