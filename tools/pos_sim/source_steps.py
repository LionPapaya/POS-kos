"""Execute marked production script steps without inventing guidance functions.

The source is parsed once and executed through the ordinary KerboScript runtime
at the fixture's configured instruction budget. Each execution gets the same
local scope lifecycle as one iteration of the production flight loop.
"""
from .kos_script_runtime import Scope, SourceParser


def marked_source(source, label, *, stop_before=None):
    begin = '// BEGIN ' + label
    end = '// END ' + label
    body = source.split(begin, 1)[1].split(end, 1)[0]
    if stop_before is not None:
        body = body.split('// BEGIN ' + stop_before, 1)[0]
    return body


class SourceStep:
    def __init__(self, runtime, source, label, *, stop_before=None):
        self.runtime = runtime
        self.source = marked_source(source, label, stop_before=stop_before)
        self.body = SourceParser(self.source, 'Orbit Main: ' + label).parse()

    def execute(self, **bindings):
        scope = Scope(self.runtime.globals)
        scope.update(bindings)
        self.runtime.execute(self.body, scope)
        return scope
