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
import os
import subprocess
import sys
from pathlib import Path

BUILTINS = set(dir(builtins))

# The archive the build is wired to when nobody sets MOALGEBRY_REPO_URL. Every
# workflow exports the variable, so a green run proves the archive works but never
# proves the default works. This is the value args.sh must supply on its own.
EXPECTED_REPO_DEFAULT = "https://raw.githubusercontent.com/mohamedalgepry/moalgebry-os/repo"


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


def check_repo_default():
    """Read the archive the build would use with MOALGEBRY_REPO_URL unset."""
    env = {key: value for key, value in os.environ.items() if key != "MOALGEBRY_REPO_URL"}
    try:
        result = subprocess.run(
            ["bash", "-c", '. ./args.sh && printf %s "$MOALGEBRY_REPO_URL"'],
            capture_output=True, text=True, env=env, timeout=120)
    except (OSError, subprocess.SubprocessError) as error:
        return [f"args.sh could not be read with MOALGEBRY_REPO_URL unset: {error}"]
    if result.returncode != 0:
        return [
            "args.sh did not survive MOALGEBRY_REPO_URL being unset, so the default "
            f"archive is unknown: {result.stderr.strip()[-400:]}"]
    value = result.stdout.strip()
    if value != EXPECTED_REPO_DEFAULT:
        return [
            f"with MOALGEBRY_REPO_URL unset the build uses {value!r} instead of the "
            f"archive {EXPECTED_REPO_DEFAULT!r}"]
    return []


def check_definition_order(path):
    """A helper used before the line that defines it fails only when the run reaches it.

    Run 51586828144 installed the whole system and then died on `NameError: name
    'drivers_record' is not defined`, because that helper was defined further down
    the file with the boot code. Compiling does not catch it, and a check that only
    asks whether the name exists somewhere does not either: this asks whether the
    definition comes before every place the name is used outside a function body.
    """
    problems = []
    lines = path.read_text().splitlines()
    defined = {}
    for number, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("def ") and "(" in stripped:
            name = stripped[4:].split("(")[0].strip()
            if name:
                defined.setdefault(name, (number, len(line) - len(line.lstrip())))
    # Where the file is not inside a def body, a call runs in file order.
    stack = []
    outside = []
    for number, line in enumerate(lines, start=1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        while stack and indent <= stack[-1][0]:
            stack.pop()
        if stripped.startswith("def ") and "(" in stripped:
            stack.append((indent, True))
            continue
        if not any(is_def for _indent, is_def in stack):
            outside.append((number, stripped))
        if stripped.endswith(":"):
            stack.append((indent, False))
    for name, (definition, _indent) in defined.items():
        for number, stripped in outside:
            if number >= definition:
                continue
            if f"{name}(" in stripped and not stripped.startswith("def "):
                problems.append(
                    f"{path}:{number}: {name}() is called before its definition on line {definition}")
                break
    return problems


def main():
    problems = []
    for path in sorted(Path("ci").glob("*.py")):
        problems.extend(check(path))
        problems.extend(check_definition_order(path))
    problems.extend(check_repo_default())
    for line in problems:
        print(line, file=sys.stderr)
    if problems:
        print(f"{len(problems)} problem(s) that would only show up once a run started",
              file=sys.stderr)
        return 1
    print("ci scripts: every called name is defined")
    print(f"the default moalgebry archive is {EXPECTED_REPO_DEFAULT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
