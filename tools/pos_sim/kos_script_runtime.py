"""Hosted KerboScript runtime for end-to-end POS mission simulations.

The small :mod:`kos_runtime` interpreter is intentionally limited to pure
guidance functions.  This module adds the control-flow and host binding needed
to execute the real POS5 entrypoint and its PDI mission libraries.  KSP-owned
objects (SHIP, BODY, maneuver nodes, GUI, and controls) are supplied by a host;
mission decisions continue to come from the checked-in ``.ks`` sources.
"""

from __future__ import annotations

import json
import math
import operator
import re
from pathlib import Path

from .kos_runtime import OpcodeScheduler
from .math3d import Vec, angle, cross, dot
from .source_audit import validate_source_bindings


TOKEN = re.compile(
    r'\s+|//[^\n]*|"(?:[^"\\]|\\.)*"|'
    r'(?:\d+\.\d+|\d+)(?:[eE][+-]?\d+)?|'
    r'@[A-Za-z_][A-Za-z_0-9]*|[A-Za-z_][A-Za-z_0-9]*|@|'
    r'<=|>=|<>|[{}()\[\],.:+*/^=<>-]'
)
PRECEDENCE = {
    "or": 1,
    "and": 2,
    "=": 3,
    "<>": 3,
    "<": 3,
    ">": 3,
    "<=": 3,
    ">=": 3,
    "+": 4,
    "-": 4,
    "*": 5,
    "/": 5,
    "^": 6,
}
OPS = {
    "-": operator.sub,
    "*": operator.mul,
    "/": operator.truediv,
    "^": operator.pow,
    "=": operator.eq,
    "<>": operator.ne,
    "<": operator.lt,
    ">": operator.gt,
    "<=": operator.le,
    ">=": operator.ge,
}


class ScriptReturned(Exception):
    def __init__(self, value):
        self.value = value


class ScriptBreak(Exception):
    pass


class Scope(dict):
    """Case-normalized kOS scope with lazy-global assignment semantics."""

    def __init__(self, parent=None, fallback=None):
        super().__init__()
        self.parent = parent
        self.fallback = fallback if parent is None else None

    @property
    def root(self):
        return self if self.parent is None else self.parent.root

    def get_value(self, name):
        name = name.lower()
        if name in self:
            return self[name]
        if self.parent is not None:
            return self.parent.get_value(name)
        if self.fallback is not None:
            return self.fallback(name)
        raise NameError(name)

    def is_defined(self, name):
        name = name.lower()
        if name in self:
            return True
        if self.parent is not None:
            return self.parent.is_defined(name)
        if self.fallback is None:
            return False
        try:
            self.fallback(name)
            return True
        except NameError:
            return False

    def assign(self, name, value):
        name = name.lower()
        if name in self:
            self[name] = value
        elif self.parent is not None and self.parent.is_defined(name):
            self.parent.assign(name, value)
        else:
            # kOS lazy globals make an otherwise undeclared SET visible to the
            # rest of the program.  POS relies on this for STEP and status.
            self.root[name] = value


class SourceParser:
    """Parse the KerboScript surface used by the POS5 dependency graph."""

    def __init__(self, source, source_name="<source>"):
        self.source_name = source_name
        self.tokens = []
        last = 0
        for match in TOKEN.finditer(source):
            if source[last : match.start()].strip():
                snippet = source[last : match.start()].strip()
                raise SyntaxError(f"{source_name}: unsupported text {snippet!r}")
            token = match.group()
            last = match.end()
            if not token.isspace() and not token.startswith("//"):
                self.tokens.append(token if token.startswith('"') else token.lower())
        if source[last:].strip():
            raise SyntaxError(f"{source_name}: unsupported text {source[last:].strip()!r}")
        self.tokens.append("<eof>")
        self.pos = 0

    def peek(self, offset=0):
        return self.tokens[min(self.pos + offset, len(self.tokens) - 1)]

    def take(self):
        token = self.peek()
        self.pos += 1
        return token

    def expect(self, token):
        found = self.take()
        if found != token:
            raise SyntaxError(
                f"{self.source_name}: expected {token!r}, got {found!r} at token {self.pos}"
            )

    def optional(self, token):
        if self.peek() == token:
            self.take()
            return True
        return False

    def parse(self):
        items = []
        while self.peek() != "<eof>":
            if self.peek() == "function":
                self.take()
                name = self.take()
                items.append(("function", name, self.block()))
            else:
                items.append(self.statement())
        return items

    def expression(self, minimum=0):
        token = self.take()
        if token in ("-", "+", "not"):
            left = ("unary", token, self.expression(6))
        elif token == "defined":
            if self.optional("("):
                name = self.take()
                self.expect(")")
            else:
                name = self.take()
            left = ("defined", name)
        elif token == "(":
            left = self.expression()
            self.expect(")")
        elif token == "{":
            statements = []
            while self.peek() != "}":
                statements.append(self.statement())
            self.expect("}")
            left = ("delegate", statements)
        elif token == "choose":
            when_true = self.expression()
            self.expect("if")
            condition = self.expression()
            self.expect("else")
            when_false = self.expression()
            left = ("choose", condition, when_true, when_false)
        elif token.startswith('"'):
            left = ("literal", json.loads(token))
        elif token and token[0].isdigit():
            left = ("literal", float(token))
        else:
            left = ("name", token)

        while True:
            token = self.peek()
            if token == ":":
                self.take()
                left = ("suffix", left, self.take())
            elif token == "@":
                self.take()
                # A trailing @ is kOS's function-to-delegate conversion.  It
                # must not invoke a zero-parameter user function while being
                # assigned to ONCLICK/ONCHANGE.
                left = ("delegate_ref", left)
            elif token == "[":
                self.take()
                key = self.expression()
                self.expect("]")
                left = ("index", left, key)
            elif token == "(":
                self.take()
                args = []
                if self.peek() != ")":
                    args.append(self.expression())
                    while self.optional(","):
                        args.append(self.expression())
                self.expect(")")
                left = ("call", left, args)
            elif token in PRECEDENCE and PRECEDENCE[token] >= minimum:
                self.take()
                right = self.expression(PRECEDENCE[token] + (0 if token == "^" else 1))
                left = ("binary", token, left, right)
            else:
                break
        return left

    def block(self):
        self.expect("{")
        statements = []
        while self.peek() != "}":
            statements.append(self.statement())
        self.expect("}")
        self.optional(".")
        return statements

    def _parameters(self):
        params = []
        while True:
            name = self.take()
            default = self.expression() if self.optional("is") else None
            params.append((name, default))
            if not self.optional(","):
                break
        self.expect(".")
        return ("params", params)

    def statement(self):
        token = self.peek()
        # Explicitly scoped parameters/functions are used by imported kOS
        # libraries. They have the same lexical lifetime as their body here.
        if token == "local" and self.peek(1) in ("parameter", "function"):
            self.take()
            return self.statement()
        if token == "function":
            self.take()
            name = self.take()
            return ("function", name, self.block())
        if token == "declare" and self.peek(1) == "parameter":
            self.take()
            self.take()
            return self._parameters()
        if token == "parameter":
            self.take()
            return self._parameters()
        if token in ("local", "global"):
            kind = self.take()
            name = self.take()
            if self.optional("is") or self.optional("to"):
                expr = self.expression()
            else:
                expr = ("literal", None)
            self.expect(".")
            return (kind, name, expr)
        if token == "list":
            self.take()
            name = self.take()
            self.expect("in")
            expression = self.expression()
            self.expect(".")
            return ("list", name, expression)
        if token == "set":
            self.take()
            target = self.expression()
            self.expect("to")
            expr = self.expression()
            self.expect(".")
            return ("set", target, expr)
        if token == "unset":
            self.take()
            name = self.take()
            self.expect(".")
            return ("unset", name)
        if token == "preserve":
            self.take()
            self.expect(".")
            return ("return", ("literal", True))
        if token == "return":
            self.take()
            expr = self.expression() if self.peek() != "." else ("literal", None)
            self.expect(".")
            return ("return", expr)
        if token == "if":
            self.take()
            condition = self.expression()
            body = self.block()
            other = []
            if self.optional("else"):
                other = [self.statement()] if self.peek() == "if" else self.block()
            return ("if", condition, body, other)
        if token == "until":
            self.take()
            condition = self.expression()
            return ("until", condition, self.block())
        if token == "when":
            self.take()
            condition = self.expression()
            self.expect("then")
            return ("when", condition, self.block())
        if token == "from":
            self.take()
            initialize = self.block()
            self.expect("until")
            condition = self.expression()
            self.expect("step")
            step = self.block()
            self.expect("do")
            return ("from", initialize, condition, step, self.block())
        if token == "for":
            self.take()
            name = self.take()
            self.expect("in")
            iterable = self.expression()
            return ("for", name, iterable, self.block())
        if token == "wait":
            self.take()
            if self.optional("until"):
                condition = self.expression()
                self.expect(".")
                return ("wait_until", condition)
            duration = self.expression()
            self.expect(".")
            return ("wait", duration)
        if token == "break":
            self.take()
            self.expect(".")
            return ("break",)
        if token in ("print", "add", "remove"):
            command = self.take()
            expr = self.expression()
            if command == "print" and self.optional("at"):
                self.expect("(")
                x = self.expression()
                self.expect(",")
                y = self.expression()
                self.expect(")")
                self.expect(".")
                return ("print_at", expr, x, y)
            self.expect(".")
            return ("command", command, expr)
        if token == "log":
            self.take()
            value = self.expression()
            self.expect("to")
            destination = self.expression()
            self.expect(".")
            return ("log", value, destination)
        if token == "lock":
            self.take()
            target = self.expression()
            self.expect("to")
            value = self.expression()
            self.expect(".")
            return ("lock", target, value)
        if token == "unlock":
            self.take()
            target = self.expression()
            self.expect(".")
            return ("unlock", target)
        if token in ("gear", "brakes", "lights", "rcs", "sas") and self.peek(1) in (
            "on",
            "off",
        ):
            command = self.take()
            state = self.take()
            self.expect(".")
            return ("action", command, state == "on")
        if token.startswith("@"):
            directive = self.take()
            value = self.take()
            self.expect(".")
            return ("directive", directive, value)
        expr = self.expression()
        self.expect(".")
        return ("expression", expr)


class ScriptRuntime:
    """Execute KerboScript source files against a virtual KSP host."""

    def __init__(self, repository_root: Path, host, body_names=()):
        self.repository_root = Path(repository_root)
        self.host = host
        self.body_names = tuple(body_names)
        self.scheduler = None
        self.function_stack = []
        self.loaded_paths = []
        self.virtualized_paths = []
        self._loaded_once = set()
        self._triggers = []
        self._running_triggers = False
        self.globals = Scope(fallback=self.host.resolve_name)
        self.globals.update(
            {
                "v": Vec,
                "vdot": dot,
                "vcrs": cross,
                "vang": angle,
                "max": max,
                "min": min,
                "sqrt": math.sqrt,
                "abs": abs,
                "ln": math.log,
                "round": lambda value, places=0: round(value, int(places)),
                "floor": math.floor,
                "ceiling": math.ceil,
                "sin": lambda value: math.sin(math.radians(value)),
                "cos": lambda value: math.cos(math.radians(value)),
                "tan": lambda value: math.tan(math.radians(value)),
                "arcsin": lambda value: math.degrees(math.asin(value)),
                "arccos": lambda value: math.degrees(math.acos(value)),
                "arctan": lambda value: math.degrees(math.atan(value)),
                "arctan2": lambda y, x: math.degrees(math.atan2(y, x)),
                "mod": lambda value, divisor: value % divisor,
                "constant": {
                    "radtodeg": 180 / math.pi,
                    "degtorad": math.pi / 180,
                    "e": math.e,
                    "pi": math.pi,
                    "g0": 9.80665,
                },
                "true": True,
                "false": False,
                "list": lambda *items: list(items),
                "lex": lambda *items: dict(zip(items[::2], items[1::2])),
                "lexicon": lambda *items: dict(zip(items[::2], items[1::2])),
                # kOS RANGE follows the usual half-open convention: the STOP
                # value is excluded (RANGE(3, 8) is 3 through 7).
                "range": lambda start, stop, step=1: list(
                    range(int(start), int(stop), int(step))
                ),
            }
        )
        self.globals.update({name.lower(): value for name, value in host.builtins().items()})
        self.globals["runpath"] = lambda path, *args: self.load_path(path, args=args, once=False)
        self.globals["runoncepath"] = lambda path, *args: self.load_path(path, args=args, once=True)

    def _charge(self, count=1):
        if self.scheduler is not None:
            function_name = self.function_stack[-1] if self.function_stack else "<script>"
            self.scheduler.charge(count, function_name)

    @staticmethod
    def _kos_string(value):
        if isinstance(value, bool):
            return "True" if value else "False"
        if value is None:
            return ""
        if isinstance(value, float) and value.is_integer():
            return str(int(value))
        return str(value)

    def _suffix(self, obj, suffix):
        suffix = suffix.lower()
        if hasattr(obj, "get_suffix"):
            return obj.get_suffix(suffix)
        if isinstance(obj, dict):
            if suffix == "copy":
                return dict(obj)
            if suffix == "istype":
                return lambda name: str(name).lower() == "lexicon"
            if suffix == "typename":
                return "Lexicon"
            if suffix == "haskey":
                return lambda key: self._index_key(obj, key) in obj
            if suffix == "add":
                return lambda key, value: obj.__setitem__(self._index_key(obj, key), value)
            if suffix == "remove":
                def remove_key(key):
                    actual_key = self._index_key(obj, key)
                    if actual_key in obj:
                        del obj[actual_key]
                        return True
                    return False
                return remove_key
            if suffix == "keys":
                return list(obj.keys())
            if suffix == "length":
                return len(obj)
            if suffix in obj:
                return obj[suffix]
            lowered = {str(key).lower(): key for key in obj}
            if suffix in lowered:
                return obj[lowered[suffix]]
            raise KeyError(suffix)
        if isinstance(obj, list):
            if suffix == "remove":
                return lambda index: obj.pop(int(index))
            if suffix == "copy":
                return list(obj)
            if suffix == "add":
                return obj.append
            if suffix == "length":
                return len(obj)
            if suffix == "clear":
                return obj.clear
            if suffix == "sublist":
                return lambda start, count: obj[int(start) : int(start) + int(count)]
        if isinstance(obj, str):
            if suffix == "length":
                return len(obj)
            if suffix == "tostring":
                return obj
            if suffix == "tonumber":
                def to_number(default=0):
                    try:
                        return float(obj)
                    except (TypeError, ValueError):
                        return default

                return to_number
            if suffix == "istype":
                return lambda name: str(name).lower() == "string"
            if suffix == "typename":
                return "String"
            if suffix == "contains":
                return lambda needle: str(needle).lower() in obj.lower()
            if suffix == "split":
                return lambda separator: obj.split(separator)
            if suffix == "replace":
                return lambda old, new: obj.replace(old, new)
        if suffix == "tostring":
            return self._kos_string(obj)
        if suffix == "tonumber":
            return lambda default=0: float(obj) if obj is not None else default
        if suffix == "istype":
            return lambda name: str(name).lower() == type(obj).__name__.lower()
        if suffix == "typename":
            return type(obj).__name__
        if hasattr(obj, suffix):
            return getattr(obj, suffix)
        raise AttributeError(f"{type(obj).__name__}:{suffix}")

    def _set_suffix(self, obj, suffix, value):
        suffix = suffix.lower()
        if hasattr(obj, "set_suffix"):
            obj.set_suffix(suffix, value)
            return
        if isinstance(obj, dict):
            if suffix in obj:
                obj[suffix] = value
                return
            lowered = {str(key).lower(): key for key in obj}
            obj[lowered.get(suffix, suffix)] = value
            return
        setattr(obj, suffix, value)

    def _index_key(self, container, key):
        if isinstance(container, (list, tuple)):
            return int(key)
        if isinstance(container, dict) and isinstance(key, str):
            folded = key.casefold()
            for existing in container:
                if isinstance(existing, str) and existing.casefold() == folded:
                    return existing
        return key

    def _assign_target(self, target, value, scope):
        kind = target[0]
        if kind == "name":
            scope.assign(target[1], value)
            return
        if kind == "index":
            container = self.evaluate(target[1], scope)
            key = self._index_key(container, self.evaluate(target[2], scope))
            container[key] = value
            return
        if kind == "suffix":
            obj = self.evaluate(target[1], scope)
            self._set_suffix(obj, target[2], value)
            return
        raise NotImplementedError(f"assignment target {target!r}")

    def evaluate(self, expr, scope, autocall=True):
        kind = expr[0]
        self._charge(3 if kind == "call" else 1)
        if kind == "literal":
            return expr[1]
        if kind == "name":
            value = scope.get_value(expr[1])
            # kOS permits a zero-parameter user function to be referenced
            # without parentheses (for example ``IF pdi_is_suborbital``).
            if autocall and callable(value) and getattr(value, "_kos_function", False):
                return value()
            return value
        if kind == "defined":
            return scope.is_defined(expr[1])
        if kind == "delegate_ref":
            return self.evaluate(expr[1], scope, autocall=False)
        if kind == "index":
            container = self.evaluate(expr[1], scope)
            key = self._index_key(container, self.evaluate(expr[2], scope))
            return container[key]
        if kind == "suffix":
            return self._suffix(self.evaluate(expr[1], scope), expr[2])
        if kind == "delegate":
            captured = scope

            def delegate(*args):
                local = Scope(captured)
                parameters = self._parameter_list(expr[1])
                self._bind_parameters(local, parameters, args)
                try:
                    self.execute(expr[1], local)
                except ScriptReturned as returned:
                    return returned.value
                return None

            return delegate
        if kind == "choose":
            return self.evaluate(expr[2], scope) if self.evaluate(expr[1], scope) else self.evaluate(expr[3], scope)
        if kind == "unary":
            value = self.evaluate(expr[2], scope)
            if expr[1] == "not":
                return not value
            return -value if expr[1] == "-" else value
        if kind == "binary":
            left = self.evaluate(expr[2], scope)
            if expr[1] == "and":
                return left and self.evaluate(expr[3], scope)
            if expr[1] == "or":
                return left or self.evaluate(expr[3], scope)
            right = self.evaluate(expr[3], scope)
            if expr[1] == "+":
                if isinstance(left, str) or isinstance(right, str):
                    return self._kos_string(left) + self._kos_string(right)
                return left + right
            # kOS string equality ignores case (including GUI option values).
            if expr[1] in ("=", "<>") and isinstance(left, str) and isinstance(right, str):
                left, right = left.casefold(), right.casefold()
            return OPS[expr[1]](left, right)
        if kind == "call":
            function = self.evaluate(expr[1], scope, autocall=False)
            return function(*(self.evaluate(argument, scope) for argument in expr[2]))
        raise NotImplementedError(expr)

    @staticmethod
    def _parameter_list(body):
        result = []
        for statement in body:
            if statement[0] == "params":
                result.extend(statement[1])
        return result

    def _bind_parameters(self, scope, parameters, args):
        if len(args) > len(parameters):
            raise TypeError("too many KerboScript arguments")
        for index, (name, default) in enumerate(parameters):
            if index < len(args):
                scope[name] = args[index]
            elif default is not None:
                scope[name] = self.evaluate(default, scope)
            else:
                raise TypeError(f"missing KerboScript argument: {name}")

    def _make_function(self, name, body, parent_scope=None):
        def call(*args):
            self.function_stack.append(name)
            try:
                scope = Scope(parent_scope or self.globals)
                self._bind_parameters(scope, self._parameter_list(body), args)
                self._charge(3)
                try:
                    self.execute(body, scope)
                except ScriptReturned as returned:
                    return returned.value
                return None
            finally:
                self._charge(2)
                self.function_stack.pop()

        call.__name__ = name
        call._kos_function = True
        return call

    def execute(self, body, scope):
        # kOS compiles named functions before executing their containing body.
        # POS assigns delegates to several nested functions before their source
        # declaration appears, so a strictly sequential interpreter is wrong.
        for statement in body:
            if statement[0] == "function":
                scope[statement[1]] = self._make_function(statement[1], statement[2], scope)
        for statement in body:
            kind = statement[0]
            self._charge()
            if kind in ("params", "directive"):
                continue
            if kind == "function":
                continue
            if kind == "local":
                scope[statement[1]] = self.evaluate(statement[2], scope)
            elif kind == "global":
                scope.root[statement[1]] = self.evaluate(statement[2], scope)
            elif kind == "list":
                scope.assign(statement[1], list(self.evaluate(statement[2], scope)))
            elif kind == "set":
                self._assign_target(statement[1], self.evaluate(statement[2], scope), scope)
            elif kind == "unset":
                scope.root.pop(statement[1].lower(), None)
            elif kind == "return":
                raise ScriptReturned(self.evaluate(statement[1], scope))
            elif kind == "expression":
                self.evaluate(statement[1], scope)
            elif kind == "if":
                selected = statement[2] if self.evaluate(statement[1], scope) else statement[3]
                self.execute(selected, Scope(scope))
            elif kind == "until":
                iterations = 0
                loop_scope = Scope(scope)
                while not self.evaluate(statement[1], scope):
                    try:
                        self.execute(statement[2], loop_scope)
                    except ScriptBreak:
                        break
                    self._charge()
                    iterations += 1
                    if iterations > self.host.maximum_loop_iterations:
                        raise RuntimeError("unbounded KerboScript UNTIL loop")
            elif kind == "when":
                self._triggers.append((statement[1], statement[2], scope))
            elif kind == "for":
                iterable = list(self.evaluate(statement[2], scope))
                loop_scope = Scope(scope)
                for value in iterable:
                    loop_scope[statement[1]] = value
                    try:
                        self.execute(statement[3], loop_scope)
                    except ScriptBreak:
                        break
            elif kind == "from":
                loop_scope = Scope(scope)
                self.execute(statement[1], loop_scope)
                iterations = 0
                while not self.evaluate(statement[2], loop_scope):
                    try:
                        self.execute(statement[4], Scope(loop_scope))
                    except ScriptBreak:
                        break
                    self.execute(statement[3], loop_scope)
                    iterations += 1
                    if iterations > self.host.maximum_loop_iterations:
                        raise RuntimeError("unbounded KerboScript FROM loop")
            elif kind == "wait":
                duration = self.evaluate(statement[1], scope)
                if self.scheduler is not None:
                    self.scheduler.wait(duration)
            elif kind == "wait_until":
                iterations = 0
                while True:
                    if self.scheduler is not None:
                        self.scheduler.wait(0)
                    if self.evaluate(statement[1], scope):
                        break
                    iterations += 1
                    if iterations > self.host.maximum_loop_iterations:
                        raise RuntimeError("unbounded KerboScript WAIT UNTIL")
            elif kind == "break":
                raise ScriptBreak()
            elif kind == "command":
                self.host.command(statement[1], self.evaluate(statement[2], scope))
            elif kind == "print_at":
                # The desktop terminal has no cursor grid, but still retains
                # the exact text output for scripts that use PRINT AT.
                self.host.command("print", self.evaluate(statement[1], scope))
            elif kind == "action":
                self.host.action(statement[1], statement[2])
            elif kind == "log":
                self.host.log(
                    self.evaluate(statement[1], scope), self.evaluate(statement[2], scope)
                )
            elif kind == "lock":
                value = self.evaluate(statement[2], scope)
                self._assign_target(statement[1], value, scope)
                self.host.lock(statement[1], value)
            elif kind == "unlock":
                self.host.unlock(statement[1])
            else:
                raise NotImplementedError(statement)

    def load_source(self, source, source_name, args=()):
        validate_source_bindings(source, source_name, self.body_names)
        items = SourceParser(source, source_name).parse()
        for item in items:
            if item[0] == "function":
                self.globals[item[1]] = self._make_function(item[1], item[2])
        statements = [item for item in items if item[0] != "function"]
        scope = Scope(self.globals)
        self._bind_parameters(scope, self._parameter_list(statements), args)
        try:
            self.execute(statements, scope)
        except ScriptReturned as returned:
            return returned.value
        return None

    @staticmethod
    def _normalize_path(path):
        normalized = str(path).replace("\\", "/")
        if normalized.lower().startswith("0:/"):
            normalized = normalized[3:]
        return normalized.lstrip("/")

    def load_path(self, path, args=(), once=False):
        relative = self._normalize_path(path)
        key = relative.lower()
        if once and key in self._loaded_once:
            return None
        if self.host.install_virtual_module(relative, self):
            if once:
                self._loaded_once.add(key)
            if relative not in self.virtualized_paths:
                self.virtualized_paths.append(relative)
            return None
        filesystem_path = self.repository_root / "Script" / relative
        if not filesystem_path.exists():
            raise FileNotFoundError(f"KerboScript path does not exist: 0:/{relative}")
        source = filesystem_path.read_text(encoding="utf-8-sig")
        self.loaded_paths.append(relative)
        result = self.load_source(source, "0:/" + relative, args=args)
        if once:
            self._loaded_once.add(key)
        return result

    def run_path_timed(self, path, args=(), ipu=2000, tick_seconds=0.02):
        if self.scheduler is not None:
            raise RuntimeError("a timed script run cannot be nested")
        scheduler = OpcodeScheduler(
            ipu=ipu, tick_seconds=tick_seconds, on_tick=self._physics_tick
        )
        self.scheduler = scheduler
        self.host.attach_runtime(self)
        try:
            result = self.load_path(path, args=args, once=False)
        finally:
            self.last_profile = scheduler.profile()
            self.scheduler = None
        return result, scheduler.profile()

    def _physics_tick(self, duration):
        self.host.physics_tick(duration)
        # Trigger work shares the opcode budget and cannot recursively fire
        # itself if its own execution consumes another physics update.
        if self._running_triggers:
            return
        self._running_triggers = True
        try:
            for trigger in tuple(self._triggers):
                condition, body, captured = trigger
                if not self.evaluate(condition, captured):
                    continue
                keep = False
                try:
                    self.execute(body, Scope(captured))
                except ScriptReturned as returned:
                    keep = returned.value is True
                if not keep:
                    self._triggers.remove(trigger)
        finally:
            self._running_triggers = False
