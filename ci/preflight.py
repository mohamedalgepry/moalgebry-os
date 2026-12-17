#!/usr/bin/env python3
"""Catch the mistakes that cost a two-hour run, in a second.

The install test takes about an hour and a half per firmware, and it has now lost
runs to a helper function that was deleted while the call to it stayed, which is a
NameError forty minutes into a build. This reads every script in ci/, compiles it,
and checks that every bare name it calls is defined somewhere in the file, imported,
assigned at module level, or a builtin.
"""
import ast
import builtins
import sys
from pathlib import Path

BUILTINS = set(dir(builtins))


def module_names(tree):
    names = set()
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            names.add(node.name)
        elif isinstance(node, ast.Name) and isinstance(node.ctx, ast.Store):
            names.add(node.id)
        elif isinstance(node, ast.Import):
            names.update(alias.asname or alias.name.split(".")[0] for alias in node.names)
        elif isinstance(node, ast.ImportFrom):
            names.update(alias.asname or alias.name for alias in node.names)
        elif isinstance(node, ast.arg):
            names.add(node.arg)
    return names


def check(path):
    source = path.read_text()
    try:
        tree = ast.parse(source, filename=str(path))
    except SyntaxError as error:
        return [f"{path}:{error.lineno}: {error.msg}"]
    defined = module_names(tree)
    problems = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name):
            name = node.func.id
            if name not in defined and name not in BUILTINS:
                problems.append(f"{path}:{node.lineno}: calls {name}() which is never defined")
    return problems


def main():
    problems = []
    for path in sorted(Path("ci").glob("*.py")):
        problems.extend(check(path))
    for line in problems:
        print(line, file=sys.stderr)
    if problems:
        print(f"{len(problems)} problem(s) that would only show up once a run started",
              file=sys.stderr)
        return 1
    print("ci scripts: every called name is defined")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
