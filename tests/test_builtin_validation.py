"""Regression tests for kOS built-in name protection."""

from pathlib import Path
import re
import tempfile
import unittest

from tools.pos_sim import builtin_catalog, source_audit
from tools.pos_sim.kos_runtime import Runtime
from tools.pos_sim.kos_script_runtime import ScriptRuntime


ROOT = Path(__file__).resolve().parents[1]

# Frozen names from the original source_audit.py catalog. Keep this list
# independent from the catalog under test so a migration cannot silently drop
# a historically protected identifier.
HISTORICAL_PROTECTED_NAMES = frozenset(
    """
    FACING FLOOR NOTE PATH WAYPOINT VESSEL CHAR TRANSFER MASS CONFIG ALTITUDE
    LATITUDE LONGITUDE NORTH R RANGE TARGET TERMINAL UP RETROGRADE STEERING
    ALT OBT V Q
    """.split()
)

EXPECTED_STOCK_BODY_NAMES = frozenset(
    """
    SUN MOHO EVE GILLY KERBIN MUN MINMUS DUNA IKE DRES JOOL LAYTHE VALL
    TYLO BOP POL EELOO
    """.split()
)


def catalog_protected_names():
    return frozenset().union(
        builtin_catalog.BUILTIN_FUNCTIONS,
        builtin_catalog.BUILTIN_BOUND_VARIABLES,
        builtin_catalog.SYSTEM_LOCKS,
        builtin_catalog.STOCK_BODY_NAMES,
        builtin_catalog.RESERVED_NAMES,
    )


def assert_clobber(test_case, source, name, line, *, source_name="bindings.ks", body_names=()):
    with test_case.assertRaises(SyntaxError) as caught:
        source_audit.validate_source_bindings(
            source,
            source_name=source_name,
            body_names=body_names,
        )

    message = str(caught.exception)
    test_case.assertIn("CLOBBERBUILTINS", message.upper())
    test_case.assertIn(name.upper(), message.upper())
    # Accept either a conventional "line N" diagnostic or a filename:line
    # location, but require the expected line number to be presented as one.
    line_pattern = rf"(?i)(?:\bline\s*[:#]?\s*|:\s*){line}\b"
    test_case.assertRegex(message, line_pattern)
    if source_name:
        test_case.assertIn(source_name, message)


class BuiltinCatalogTest(unittest.TestCase):
    def test_catalog_reexports_existing_names_and_preserves_historical_fixture(self):
        reexported = (
            "BUILTIN_FUNCTIONS",
            "BUILTIN_BOUND_VARIABLES",
            "BUILTIN_SETTABLE_VARIABLES",
            "SYSTEM_LOCKS",
            "READ_ONLY_BUILTINS",
            "READ_ONLY_SHIP_SUFFIXES",
        )
        for constant_name in reexported:
            with self.subTest(constant=constant_name):
                self.assertIs(
                    getattr(source_audit, constant_name),
                    getattr(builtin_catalog, constant_name),
                )

        actual_protected_names = {name.upper() for name in catalog_protected_names()}
        self.assertTrue(
            HISTORICAL_PROTECTED_NAMES <= actual_protected_names,
            sorted(HISTORICAL_PROTECTED_NAMES - actual_protected_names),
        )
        self.assertEqual(
            {name.upper() for name in builtin_catalog.STOCK_BODY_NAMES},
            EXPECTED_STOCK_BODY_NAMES,
        )

    def test_catalog_names_are_checked_in_all_binding_forms(self):
        protected_names = sorted(catalog_protected_names(), key=str.upper)
        self.assertTrue(protected_names)

        for raw_name in protected_names:
            name = raw_name.upper()
            forms = (
                ("function", f"function {name} {{ }}", 1, False),
                ("local", f"function holder {{\n    local {name} to 1.\n}}", 2, False),
                ("global", f"global {name} to 1.", 1, False),
                # The protected name is a nonfirst, next-line parameter.
                (
                    "parameter",
                    f"function holder {{\n    parameter ordinary,\n        {name}.\n}}",
                    3,
                    False,
                ),
                ("for", f"for {name} in LIST(1) {{ }}", 1, False),
                (
                    "set",
                    f"SET {name} TO 1.",
                    1,
                    name in builtin_catalog.BUILTIN_SETTABLE_VARIABLES,
                ),
                (
                    "lock",
                    f"LOCK {name} TO 1.",
                    1,
                    name in builtin_catalog.SYSTEM_LOCKS,
                ),
            )
            for form, source, line, allowed in forms:
                with self.subTest(name=name, form=form):
                    if allowed:
                        source_audit.validate_source_bindings(source)
                    else:
                        assert_clobber(self, source, name, line)

    def test_optional_custom_body_names_are_protected(self):
        custom_body = "VALLEN"
        source = f"function dead_code {{\n    global {custom_body} to 1.\n}}"
        assert_clobber(
            self,
            source,
            custom_body,
            2,
            source_name="custom-body.ks",
            body_names=(custom_body,),
        )
        with self.assertRaisesRegex(SyntaxError, "CLOBBERBUILTINS"):
            Runtime(source, body_names=(custom_body,))

    def test_read_only_ship_suffix_writes_are_rejected_but_reads_are_safe(self):
        for suffix in sorted(builtin_catalog.READ_ONLY_SHIP_SUFFIXES):
            with self.subTest(suffix=suffix, operation="set"):
                assert_clobber(self, f"SET SHIP:{suffix} TO 1.", suffix, 1)
            with self.subTest(suffix=suffix, operation="lock"):
                assert_clobber(self, f"LOCK SHIP:{suffix} TO 1.", suffix, 1)

        source_audit.validate_source_bindings(
            "function read_ship {\n"
            "    return SHIP:ALTITUDE + SHIP:LATITUDE + SHIP:LONGITUDE.\n"
            "}"
        )

    def test_list_toggle_and_on_off_mutations_check_their_targets(self):
        for source in (
            "LIST FILES IN ALTITUDE.",
            "TOGGLE ALTITUDE.",
            "ALTITUDE ON.",
            "ALTITUDE OFF.",
        ):
            with self.subTest(source=source):
                assert_clobber(self, source, "ALTITUDE", 1)

        # These are actual writable control variables/actions in kOS.
        for source in (
            "SET RCS TO TRUE.",
            "SET GEAR TO FALSE.",
            "LOCK THROTTLE TO 0.5.",
            "LOCK STEERING TO SHIP:UP.",
            "RCS ON.",
            "GEAR OFF.",
            "SAS ON.",
            "LIGHTS OFF.",
            "LIST FILES IN output_files.",
        ):
            with self.subTest(allowed_source=source):
                source_audit.validate_source_bindings(source)

    def test_comments_strings_map_keys_and_suffix_reads_do_not_create_bindings(self):
        source = (
            "// local ALTITUDE to 1.\n"
            "function harmless {\n"
            '    local data to lex("TARGET", "SET RANGE TO 2.").\n'
            '    print "global RETROGRADE to 3.".\n'
            "    return SHIP:ALTITUDE + NORTH + RANGE(1, 2).\n"
            "}"
        )
        source_audit.validate_source_bindings(source)

    def test_uppercase_ks_files_are_included_in_tree_audit(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            script_root = root / "Script"
            script_root.mkdir()
            uppercase_source = script_root / "Uppercase.KS"
            uppercase_source.write_text(
                "function probe {\n    local altitude to 1.\n}\n",
                encoding="utf-8",
            )

            paths, findings = source_audit.audit_tree(root)

        self.assertIn(uppercase_source, paths)
        matching = [finding for finding in findings if finding.path == uppercase_source]
        self.assertTrue(matching)
        self.assertTrue(any("ALTITUDE" in finding.message.upper() for finding in matching))
        self.assertTrue(any(finding.line == 2 for finding in matching))


class _MinimalHost:
    """Small host surface for proving load_source validates before effects."""

    maximum_loop_iterations = 10

    def __init__(self):
        self.logs = []

    def resolve_name(self, name):
        raise NameError(name)

    def builtins(self):
        return {}

    def install_virtual_module(self, relative, runtime):
        return False

    def log(self, value, destination):
        self.logs.append((value, destination))


class RuntimeBuiltinValidationTest(unittest.TestCase):
    def test_pure_runtime_rejects_clobber_in_an_unused_function(self):
        source = "function never_called {\n    local altitude to 1.\n}"
        with self.assertRaisesRegex(SyntaxError, "CLOBBERBUILTINS"):
            Runtime(source)

    def test_script_runtime_validates_before_host_logs_and_global_assignments(self):
        host = _MinimalHost()
        runtime = ScriptRuntime(ROOT, host)
        source = (
            'LOG "must not be emitted" TO "fixture".\n'
            "GLOBAL marker_before_validation TO 1.\n"
            "FUNCTION unused {\n"
            "    LOCAL ALTITUDE TO 2.\n"
            "}"
        )

        with self.assertRaises(SyntaxError) as caught:
            runtime.load_source(source, "unused-function.ks")

        self.assertIn("CLOBBERBUILTINS", str(caught.exception).upper())
        self.assertIn("ALTITUDE", str(caught.exception).upper())
        self.assertRegex(str(caught.exception), r"(?i)(?:\bline\s*[:#]?\s*|:\s*)4\b")
        self.assertEqual(host.logs, [])
        self.assertNotIn("marker_before_validation", runtime.globals)
        self.assertNotIn("unused", runtime.globals)

    def test_script_runtime_checks_custom_body_names_before_execution(self):
        host = _MinimalHost()
        runtime = ScriptRuntime(ROOT, host, body_names=("VALLEN",))
        source = (
            'LOG "must not be emitted" TO "fixture".\n'
            "FUNCTION unused {\n"
            "    LOCAL VALLEN TO 2.\n"
            "}"
        )

        with self.assertRaises(SyntaxError) as caught:
            runtime.load_source(source, "custom-body-unused-function.ks")

        self.assertIn("CLOBBERBUILTINS", str(caught.exception).upper())
        self.assertIn("VALLEN", str(caught.exception).upper())
        self.assertEqual(host.logs, [])
        self.assertNotIn("unused", runtime.globals)

    def test_python_can_still_inject_a_global_named_like_a_kos_builtin(self):
        runtime = Runtime("function read_injected { return q. }")
        runtime.globals["q"] = 37
        self.assertEqual(runtime.call("read_injected"), 37)


if __name__ == "__main__":
    unittest.main()
