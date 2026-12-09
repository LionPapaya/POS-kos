"""Fast static checks for the KerboScript tree before KSP is opened."""

from dataclasses import dataclass
import re
from pathlib import Path


RUN_PATH = re.compile(r"\b(?:runpath|runoncepath)\s*\(\s*\"([^\"]+)\"", re.IGNORECASE)
FUNCTION_NAME = re.compile(r"\bfunction\s+([a-z_][a-z0-9_]*)\s*\{", re.IGNORECASE)
DEFINED_NAME = re.compile(r"\bdefined\s*(?:\(\s*)?([a-z_][a-z0-9_]*)\b", re.IGNORECASE)

# Re-export the catalog names for existing audit clients.
from tools.pos_sim.builtin_catalog import (
    BUILTIN_FUNCTIONS, BUILTIN_BOUND_VARIABLES, BUILTIN_SETTABLE_VARIABLES,
    SYSTEM_LOCKS, READ_ONLY_BUILTINS, READ_ONLY_SHIP_SUFFIXES,
    STOCK_BODY_NAMES, RESERVED_NAMES, CATALOG_VERSION,
)

# Token offsets survive masking, so diagnostics point at the actual binding.
BINDING_TOKEN = re.compile(r"[a-z_][a-z0-9_]*|(?:\d+(?:\.\d+)?(?:e[+-]?\d+)?)|[^\s]", re.IGNORECASE)
IDENTIFIER = re.compile(r"[a-z_][a-z0-9_]*\Z", re.IGNORECASE)
SHIP_SUFFIX_WRITE = re.compile(
    r"\b(?:set|lock)\s+ship\s*:\s*([a-z_][a-z0-9_]*)\s+to\b", re.IGNORECASE,
)


def _binding_declarations(code):
    """Read binding positions from tokens, including nested and comma forms.

    This is independent of either trajectory interpreter's supported grammar.
    A declaration inside an unused function is still checked.
    """
    tokens = [(match.group().lower(), match.start()) for match in BINDING_TOKEN.finditer(code)]
    bindings = {}

    def word(index):
        return tokens[index][0] if 0 <= index < len(tokens) else ""

    def add(index, kind):
        if IDENTIFIER.fullmatch(word(index)):
            name, offset = tokens[index]
            bindings[offset] = (code[offset:offset+len(name)], offset, kind)

    def comma_bindings(start, kind, separator=None):
        index, depth = start, 0
        expecting_name = True
        while index < len(tokens):
            token = word(index)
            if depth == 0 and token in (".", "}"):
                break
            if expecting_name:
                if separator is None or word(index+1) in separator:
                    add(index, kind)
                expecting_name = False
            if token in ("(", "[", "{"):
                depth += 1
            elif token in (")", "]", "}"):
                depth -= 1
            elif token == "," and depth == 0:
                expecting_name = True
            index += 1

    for index, (token, offset) in enumerate(tokens):
        # Suffixes and members are not unqualified variable declarations.
        if word(index-1) in (":", "@"):
            continue
        if token == "function":
            if word(index+2) == "{":
                add(index+1, "function")
        elif token == "parameter":
            comma_bindings(index+1, "parameter")
        elif token == "for" and word(index+2) == "in":
            add(index+1, "for")
        elif token in ("declare", "local", "global"):
            start = index+1
            if word(start) in ("local", "global"):
                start += 1
            if word(start) not in ("function", "parameter", "lock"):
                comma_bindings(start, "declaration", {"to", "is"})
        elif token in ("set", "lock"):
            comma_bindings(index+1, token, {"to"})
        elif token == "list" and word(index+2) in ("in", "into"):
            add(index+3, "set")
        elif token == "toggle":
            if word(index+2) == ".":
                add(index+1, "set")
        elif token in ("on", "off") and word(index+1) == ".":
            # Boolean assignment syntax: RCS ON.
            if word(index-2) in ("", ".", "{", "}"):
                add(index-1, "set")
    return sorted(bindings.values(), key=lambda item: item[1])


@dataclass(frozen=True)
class Finding:
    severity: str
    path: Path
    line: int
    message: str


def _without_comments(source):
    output = []
    in_string = False
    escaped = False
    index = 0
    while index < len(source):
        char = source[index]
        if in_string:
            output.append(char)
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            index += 1
            continue
        if char == '"':
            in_string = True
            output.append(char)
            index += 1
            continue
        if char == "/" and index + 1 < len(source) and source[index + 1] == "/":
            while index < len(source) and source[index] != "\n":
                output.append(" ")
                index += 1
            continue
        output.append(char)
        index += 1
    return "".join(output)


def _without_strings(source):
    """Mask quoted text while retaining newlines and source offsets."""
    output = list(source)
    in_string = False
    escaped = False
    for index, char in enumerate(source):
        if in_string:
            if char != "\n":
                output[index] = " "
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
        elif char == '"':
            output[index] = " "
            in_string = True
    return "".join(output)


def _resolve_volume_zero(script_root, value):
    value = value.replace("\\", "/")
    if value.lower().startswith("0:/"):
        relative = value[3:]
    elif value.startswith("/"):
        relative = value[1:]
    else:
        return None
    candidate = script_root / relative
    if not candidate.suffix:
        candidate = candidate.with_suffix(".ks")
    if candidate.exists():
        return candidate
    # kOS source frequently runs on case-insensitive installations. Return a
    # case-insensitive match but let the caller warn about portability.
    current = script_root
    for part in Path(relative).with_suffix(".ks").parts:
        matches = [child for child in current.iterdir() if child.name.lower() == part.lower()] if current.exists() else []
        if not matches:
            return candidate
        current = matches[0]
    return current


def audit_file(path, script_root, function_names=None, body_names=()):
    path = Path(path)
    findings = []
    try:
        source = path.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError as exc:
        return [Finding("error", path, exc.start, "source is not valid UTF-8")]
    clean = _without_comments(source)
    code = _without_strings(clean)
    if function_names is None:
        function_names = {match.group(1).lower() for match in FUNCTION_NAME.finditer(code)}
    # A bare function name can auto-invoke in kOS. DEFINED is a variable
    # existence check, not a safe callable-presence check; the hosted runtime
    # previously accepted this and missed missing-argument failures in KSP.
    for match in DEFINED_NAME.finditer(code):
        name = match.group(1)
        if name.lower() in function_names:
            findings.append(Finding(
                "error", path, code.count("\n", 0, match.start()) + 1,
                f"DEFINED targets function '{name}'; call it explicitly or check a readiness variable",
            ))
    stack = []
    pairs = {"}": "{", ")": "(", "]": "["}
    in_string = False
    escaped = False
    for index, char in enumerate(clean):
        if in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            continue
        if char == '"':
            in_string = True
        elif char in "{([":
            stack.append((char, index))
        elif char in "})]":
            if not stack or stack[-1][0] != pairs[char]:
                findings.append(Finding("error", path, clean.count("\n", 0, index) + 1, f"unmatched {char}"))
            else:
                stack.pop()
    if in_string:
        findings.append(Finding("error", path, clean.count("\n") + 1, "unterminated string"))
    for char, index in stack:
        findings.append(Finding("error", path, clean.count("\n", 0, index) + 1, f"unclosed {char}"))

    for match in RUN_PATH.finditer(clean):
        resolved = _resolve_volume_zero(script_root, match.group(1))
        if resolved is None:
            continue
        line = clean.count("\n", 0, match.start()) + 1
        if not resolved.exists():
            findings.append(Finding("warning", path, line, f"static RUNPATH target does not exist: {match.group(1)}"))
        else:
            requested = Path(match.group(1)).name
            if requested and requested.lower() == resolved.name.lower() and requested != resolved.name:
                findings.append(Finding("warning", path, line, f"RUNPATH case differs from disk: {match.group(1)}"))

    findings.extend(binding_findings(source, path, body_names))

    return findings


def audit_tree(repository_root, body_names=()):
    repository_root = Path(repository_root)
    script_root = repository_root / "Script"
    findings = []
    paths = sorted(path for path in script_root.rglob("*")
                   if path.is_file() and path.suffix.lower() == ".ks")
    function_names = set()
    for path in paths:
        try:
            code = _without_strings(_without_comments(path.read_text(encoding="utf-8-sig")))
        except UnicodeDecodeError:
            continue  # audit_file supplies the source diagnostic below.
        function_names.update(match.group(1).lower() for match in FUNCTION_NAME.finditer(code))
    for path in paths:
        findings.extend(audit_file(path, script_root, function_names, body_names))
    return paths, findings


def binding_findings(source, path="<source>", body_names=()):
    """Shared compile-time check; never reads vessel state or consumes IPU."""
    findings = []
    path = Path(path)
    code = _without_strings(_without_comments(source))
    extra_names = frozenset(name.upper() for name in body_names)
    for name, offset, binding_kind in _binding_declarations(code):
        upper = name.upper()
        if upper not in RESERVED_NAMES | extra_names:
            continue
        # SET is how supported settable bound values are used, and LOCK is how
        # the four system control locks are created. Those forms are legal.
        if binding_kind == "set" and upper in BUILTIN_SETTABLE_VARIABLES:
            continue
        if binding_kind == "lock" and upper in SYSTEM_LOCKS:
            continue

        line = code.count("\n", 0, offset) + 1
        if upper in BUILTIN_FUNCTIONS:
            message = f"variable name '{name}' clobbers kOS built-in function '{upper}'"
        elif upper in SYSTEM_LOCKS:
            message = f"variable name '{name}' clobbers kOS system lock '{upper}'"
        elif upper in STOCK_BODY_NAMES | extra_names:
            message = f"variable name '{name}' clobbers kOS body/binding name '{upper}'"
        elif upper in READ_ONLY_BUILTINS:
            message = f"variable name '{name}' clobbers read-only kOS built-in '{upper}'"
        else:
            message = f"variable name '{name}' clobbers kOS built-in variable '{upper}'"
        findings.append(Finding("error", path, line, message))
    for match in SHIP_SUFFIX_WRITE.finditer(code):
        suffix = match.group(1).upper()
        if suffix in READ_ONLY_SHIP_SUFFIXES:
            line = code.count("\n", 0, match.start()) + 1
            findings.append(Finding(
                "error", path, line,
                f"cannot write read-only kOS suffix 'SHIP:{suffix}'",
            ))
    return findings


def validate_source_bindings(source, source_name="<source>", body_names=()):
    """Reject unsafe source before any function is installed or executed."""
    findings = binding_findings(source, source_name, body_names)
    if findings:
        details = "\n".join(f"{item.path}:{item.line}: {item.message}" for item in findings)
        raise SyntaxError("CLOBBERBUILTINS source validation failed:\n" + details)
