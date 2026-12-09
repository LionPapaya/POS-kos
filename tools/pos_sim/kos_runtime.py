"""Execute the pure KerboScript guidance in desktop numerical tests.

This deliberately small interpreter supports the mathematical subset used by
pdi_guidance.ks. It rejects unknown syntax/suffixes rather than skipping it.
It is not a replacement for compiling and flying the scripts in KSP/kOS.
"""
from dataclasses import dataclass
import math
import operator
import re
from collections import defaultdict

from tools.pos_sim.math3d import Vec, angle, cross, dot
from tools.pos_sim.source_audit import validate_source_bindings


@dataclass(frozen=True)
class ExecutionProfile:
    """Approximate kOS work and the physics time consumed by that work."""

    total_opcodes: int
    physics_updates: int
    elapsed_time: float
    waits: int
    max_opcodes_in_update: int
    by_function: dict


class OpcodeScheduler:
    """Apply kOS-style IPU boundaries to the desktop interpreter.

    kOS compiles source to smaller opcodes, while this interpreter executes an
    AST.  Each AST operation is therefore assigned a conservative opcode
    weight.  The count is approximate, but the scheduling boundary matches the
    real VM: when the budget is exhausted, execution resumes after one physics
    tick.  WAIT always yields at least one tick, including WAIT 0.
    """

    def __init__(self, ipu=2000, tick_seconds=0.02, on_tick=None):
        if ipu <= 0:
            raise ValueError("ipu must be positive")
        if tick_seconds <= 0:
            raise ValueError("tick_seconds must be positive")
        self.ipu = int(ipu)
        self.tick_seconds = float(tick_seconds)
        self.on_tick = on_tick
        self.remaining = self.ipu
        self.total = 0
        self.updates = 1
        self.elapsed = 0.0
        self.waits = 0
        self.used_this_update = 0
        self.max_used = 0
        self.by_function = defaultdict(int)

    def _advance_tick(self):
        self.max_used = max(self.max_used, self.used_this_update)
        self.elapsed += self.tick_seconds
        self.updates += 1
        self.remaining = self.ipu
        self.used_this_update = 0
        if self.on_tick is not None:
            self.on_tick(self.tick_seconds)

    def charge(self, count=1, function_name="<script>"):
        count = max(0, int(count))
        while count:
            if self.remaining == 0:
                self._advance_tick()
            amount = min(count, self.remaining)
            self.remaining -= amount
            self.used_this_update += amount
            self.total += amount
            self.by_function[function_name] += amount
            count -= amount

    def wait(self, duration=0.0):
        self.waits += 1
        tick_count = max(1, int(math.ceil(max(0.0, float(duration)) / self.tick_seconds)))
        for _ in range(tick_count):
            self._advance_tick()

    def profile(self):
        return ExecutionProfile(
            total_opcodes=self.total,
            physics_updates=self.updates,
            elapsed_time=self.elapsed,
            waits=self.waits,
            max_opcodes_in_update=max(self.max_used, self.used_this_update),
            by_function=dict(sorted(self.by_function.items(), key=lambda item: (-item[1], item[0]))),
        )


class Scope(dict):
    def __init__(self, parent=None):
        super().__init__()
        self.parent = parent

    def get_value(self, name):
        if name in self: return self[name]
        if self.parent is not None: return self.parent.get_value(name)
        raise NameError(name)

    def assign(self, name, value):
        if name in self: self[name] = value
        elif self.parent is not None: self.parent.assign(name, value)
        else: raise NameError(name)


class Returned(Exception):
    def __init__(self, value): self.value = value


TOKEN = re.compile(r'\s+|//[^\n]*|"(?:[^"\\]|\\.)*"|(?:\d+\.\d+|\d+)(?:[eE][+-]?\d+)?|[A-Za-z_][A-Za-z_0-9]*|<=|>=|<>|[{}()\[\],.:+*/^=<>-]')
PRECEDENCE = {'or': 1, 'and': 2, '=': 3, '<>': 3, '<': 3, '>': 3, '<=': 3, '>=': 3, '+': 4, '-': 4, '*': 5, '/': 5, '^': 6}
OPS = {'+': operator.add, '-': operator.sub, '*': operator.mul, '/': operator.truediv,
       '^': operator.pow, '=': operator.eq, '<>': operator.ne, '<': operator.lt,
       '>': operator.gt, '<=': operator.le, '>=': operator.ge}


class Runtime:
    def __init__(self, source, body_names=()):
        validate_source_bindings(source, body_names=body_names)
        self.tokens = []
        last = 0
        for match in TOKEN.finditer(source):
            if source[last:match.start()].strip(): raise SyntaxError(source[last:match.start()])
            token = match.group()
            last = match.end()
            if not token.isspace() and not token.startswith('//'):
                self.tokens.append(token if token.startswith('"') else token.lower())
        if source[last:].strip(): raise SyntaxError(source[last:])
        self.tokens.append('<eof>')
        self.pos = 0
        self.scheduler = None
        self.function_stack = []
        self.output = []
        self.globals = Scope()
        self.globals.update({
            'v': Vec, 'vdot': dot, 'vcrs': cross, 'vang': angle, 'max': max, 'min': min,
            'sqrt': math.sqrt, 'abs': abs, 'ln': math.log, 'round': round,
            'sin': lambda x: math.sin(math.radians(x)), 'cos': lambda x: math.cos(math.radians(x)),
            'tan': lambda x: math.tan(math.radians(x)), 'arcsin': lambda x: math.degrees(math.asin(x)),
            'constant': {'radtodeg': 180/math.pi, 'degtorad': math.pi/180, 'e': math.e},
            'true': True, 'false': False, 'list': lambda *a: list(a),
            'lex': lambda *a: dict(zip(a[::2], a[1::2])),
        })
        while self.peek() != '<eof>':
            self.expect('function')
            name = self.take()
            body = self.block()
            self.globals[name] = self.make_function(name, body)

    def _charge(self, count=1):
        if self.scheduler is not None:
            function_name = self.function_stack[-1] if self.function_stack else "<load>"
            self.scheduler.charge(count, function_name)

    def peek(self): return self.tokens[self.pos]
    def take(self):
        token = self.peek()
        self.pos += 1
        return token
    def expect(self, token):
        found = self.take()
        if found != token: raise SyntaxError(f'Expected {token}, got {found} at token {self.pos}')
    def optional(self, token):
        if self.peek() == token:
            self.take()
            return True
        return False

    def expression(self, minimum=0):
        token = self.take()
        if token in ('-', '+', 'not'):
            left = ('unary', token, self.expression(6))
        elif token == '(':
            left = self.expression()
            self.expect(')')
        elif token.startswith('"'): left = ('literal', token[1:-1])
        elif token[0].isdigit(): left = ('literal', float(token))
        else: left = ('name', token)
        while True:
            token = self.peek()
            if token == ':':
                self.take()
                left = ('suffix', left, self.take())
            elif token == '[':
                self.take()
                key = self.expression()
                self.expect(']')
                left = ('index', left, key)
            elif token == '(':
                self.take()
                args = []
                if self.peek() != ')':
                    args.append(self.expression())
                    while self.optional(','): args.append(self.expression())
                self.expect(')')
                left = ('call', left, args)
            elif token in PRECEDENCE and PRECEDENCE[token] >= minimum:
                self.take()
                right = self.expression(PRECEDENCE[token]+(0 if token == '^' else 1))
                left = ('binary', token, left, right)
            else: break
        return left

    def block(self):
        self.expect('{')
        statements = []
        while self.peek() != '}': statements.append(self.statement())
        self.expect('}')
        self.optional('.')
        return statements

    def statement(self):
        token = self.peek()
        if token == 'print':
            self.take()
            value = self.expression()
            self.expect('.')
            return ('print', value)
        if token == 'local' and self.tokens[self.pos + 1] == 'parameter':
            self.take()
            return self.statement()
        if token == 'parameter':
            self.take()
            params = []
            while True:
                name = self.take()
                default = self.expression() if self.optional('is') else None
                params.append((name, default))
                if not self.optional(','): break
            self.expect('.')
            return ('params', params)
        if token == 'local':
            self.take()
            name = self.take()
            if not self.optional('to'):
                self.expect('is')
            expr = self.expression()
            self.expect('.')
            return ('local', name, expr)
        if token == 'set':
            self.take()
            target = self.expression()
            self.expect('to')
            expr = self.expression()
            self.expect('.')
            return ('set', target, expr)
        if token == 'return':
            self.take()
            expr = self.expression() if self.peek() != '.' else ('literal', None)
            self.expect('.')
            return ('return', expr)
        if token == 'if':
            self.take()
            cond = self.expression()
            body = self.block()
            other = []
            if self.optional('else'):
                other = [self.statement()] if self.peek() == 'if' else self.block()
            return ('if', cond, body, other)
        if token == 'until':
            self.take()
            cond = self.expression()
            return ('until', cond, self.block())
        if token == 'for':
            self.take()
            name = self.take()
            self.expect('in')
            iterable = self.expression()
            return ('for', name, iterable, self.block())
        if token == 'wait':
            self.take()
            if self.optional('until'):
                cond = self.expression()
                self.expect('.')
                return ('wait_until', cond)
            duration = self.expression()
            self.expect('.')
            return ('wait', duration)
        expr = self.expression()
        self.expect('.')
        return ('expression', expr)

    def make_function(self, name, body):
        def call(*args):
            self.function_stack.append(name)
            try:
                scope = Scope(self.globals)
                params = [parameter for statement in body if statement[0] == 'params'
                          for parameter in statement[1]]
                if len(args) > len(params): raise TypeError('Too many arguments')
                for index, (param_name, default) in enumerate(params):
                    if index < len(args): scope[param_name] = args[index]
                    elif default is not None: scope[param_name] = self.evaluate(default, scope)
                    else: raise TypeError(f'Missing argument: {param_name}')
                self._charge(3)  # push scope, argument marker, call
                try: self.execute(body, scope)
                except Returned as ret: return ret.value
            finally:
                self._charge(2)  # return and pop scope
                self.function_stack.pop()
        return call

    def evaluate(self, expr, scope):
        kind = expr[0]
        self._charge(3 if kind == 'call' else 1)
        if kind == 'literal': return expr[1]
        if kind == 'name': return scope.get_value(expr[1])
        if kind == 'index':
            container = self.evaluate(expr[1], scope)
            key = self.evaluate(expr[2], scope)
            return container[int(key) if isinstance(container, list) else key]
        if kind == 'suffix':
            obj = self.evaluate(expr[1], scope)
            suffix = expr[2]
            if isinstance(obj, dict):
                if suffix == 'copy': return obj.copy()
                if suffix == 'haskey': return lambda key: key in obj
                if suffix == 'add': return lambda key, val: obj.__setitem__(key, val)
                return obj[suffix]
            if isinstance(obj, list):
                if suffix == 'add': return obj.append
                if suffix == 'length': return len(obj)
                if suffix == 'copy': return obj.copy()
            return getattr(obj, suffix)
        if kind == 'unary':
            value = self.evaluate(expr[2], scope)
            return not value if expr[1] == 'not' else (-value if expr[1] == '-' else value)
        if kind == 'binary':
            left = self.evaluate(expr[2], scope)
            if expr[1] == 'and': return left and self.evaluate(expr[3], scope)
            if expr[1] == 'or': return left or self.evaluate(expr[3], scope)
            return OPS[expr[1]](left, self.evaluate(expr[3], scope))
        if kind == 'call':
            return self.evaluate(expr[1], scope)(*(self.evaluate(a, scope) for a in expr[2]))
        raise NotImplementedError(expr)

    def execute(self, body, scope):
        for stmt in body:
            kind = stmt[0]
            self._charge()
            if kind == 'params': continue
            if kind == 'local': scope[stmt[1]] = self.evaluate(stmt[2], scope)
            elif kind == 'print': self.output.append(self.evaluate(stmt[1], scope))
            elif kind == 'set':
                target, value = stmt[1], self.evaluate(stmt[2], scope)
                if target[0] == 'name': scope.assign(target[1], value)
                elif target[0] == 'index':
                    obj = self.evaluate(target[1], scope)
                    key = self.evaluate(target[2], scope)
                    obj[int(key) if isinstance(obj, list) else key] = value
                else: raise NotImplementedError(target)
            elif kind == 'return': raise Returned(self.evaluate(stmt[1], scope))
            elif kind == 'expression': self.evaluate(stmt[1], scope)
            elif kind == 'if':
                self.execute(stmt[2] if self.evaluate(stmt[1], scope) else stmt[3], Scope(scope))
            elif kind == 'until':
                count = 0
                while not self.evaluate(stmt[1], scope):
                    self._charge()  # loop branch
                    self.execute(stmt[2], Scope(scope))
                    count += 1
                    if count > 10000: raise RuntimeError('Unbounded test loop')
            elif kind == 'for':
                for item in self.evaluate(stmt[2], scope):
                    self._charge()  # loop iteration
                    loop_scope = Scope(scope)
                    loop_scope[stmt[1]] = item
                    self.execute(stmt[3], loop_scope)
            elif kind == 'wait':
                duration = self.evaluate(stmt[1], scope)
                if self.scheduler is not None:
                    self.scheduler.wait(duration)
            elif kind == 'wait_until':
                count = 0
                while True:
                    if self.scheduler is not None:
                        self.scheduler.wait(0)
                    if self.evaluate(stmt[1], scope):
                        break
                    count += 1
                    if count > 10000: raise RuntimeError('Unbounded WAIT UNTIL')
            else: raise NotImplementedError(stmt)

    def call(self, name, *args): return self.globals.get_value(name.lower())(*args)

    def call_timed(self, name, *args, ipu=2000, tick_seconds=0.02, on_tick=None):
        """Call a real KerboScript function with a kOS-style CPU budget."""
        if self.scheduler is not None:
            raise RuntimeError("a timed call cannot be nested inside another timed call")
        scheduler = OpcodeScheduler(ipu=ipu, tick_seconds=tick_seconds, on_tick=on_tick)
        self.scheduler = scheduler
        try:
            result = self.call(name, *args)
        finally:
            self.scheduler = None
        return result, scheduler.profile()
