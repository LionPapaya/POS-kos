#!/usr/bin/env python3
"""Semantic regression checks for the source index and passive recording."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE));sys.path.insert(0,str(HERE.parent))
from build_graph import parse_kos, parse_python, group_for
from capture_execution import CodeTrace
from tools.pos_sim.kos_runtime import Runtime

class IndexTest(unittest.TestCase):
    def test_guidance_is_not_mistaken_for_gui(self):
        self.assertEqual(group_for(Path('Script/Libraries/Poseidon_SSTO/PDI/pdi_guidance.ks')),'guidance')
        self.assertEqual(group_for(Path('Script/Libraries/Poseidon_SSTO/vacuum_ascent_guidance.ks')),'guidance')
        self.assertEqual(group_for(Path('Script/Libraries/Poseidon_SSTO/ascent_gui.ks')),'interface')

    def test_kos_comments_strings_delegates_defaults_and_scope(self):
        source='''// function bogus { fake(). }
global vehicle_state is lex().
vehicle_state:add("tick", {
    parameter interval is 0.25, config is lex("a", 1, "b", 2), target.
    local text is "function hidden { fake(). }".
    update_control(interval).
}).
function update_control {
    parameter interval.
    local output is interval * 2.
    set output to 3.
    return output.
}
runoncepath("0:/Libraries/control.ks").
'''
        functions,variables,calls,imports=parse_kos('Script/test.ks',source)
        self.assertEqual([f['name'] for f in functions],['vehicle_state:tick','update_control'])
        self.assertEqual(functions[0]['params'],['interval','config','target'])
        self.assertFalse(any(c['name']=='fake' for c in calls))
        call=next(c for c in calls if c['name']=='update_control')
        self.assertEqual(call['from'],functions[0]['id'])
        output=next(v for v in variables if v['name']=='output')
        self.assertEqual(output['writes'],[11]);self.assertEqual(output['scope'],functions[1]['id'])
        self.assertEqual(imports[0]['path'],'Script/Libraries/control.ks')

    def test_python_nested_scopes_and_actual_ast_calls(self):
        functions,variables,calls,imports=parse_python('test.py','''from tools.pos_sim.math3d import Vec
class Guidance:
    def command(self, target):
        note = "fake_call()"
        def clamp(value):
            return max(0, value)
        return clamp(target)
''')
        self.assertEqual([f['name'] for f in functions],['Guidance','Guidance.command','Guidance.command.clamp'])
        self.assertEqual([c['name'] for c in calls],['max','clamp'])
        self.assertEqual(calls[0]['from'],functions[2]['id'])
        self.assertEqual(imports[0]['path'],'tools.pos_sim.math3d')

    def test_repeated_local_names_do_not_merge_writes(self):
        _,variables,_,_=parse_kos('scope.ks','function one { local output is 1. set output to 2. }\nfunction two { local output is 2. set output to 3. }')
        self.assertEqual([v['writes'] for v in variables],[[1],[2]])
        _,variables,_,_=parse_python('scope.py','def one():\n    output=1\n    return output\ndef two():\n    output=2\n    return output\n')
        outputs=[v for v in variables if v['name']=='output']
        self.assertEqual([v['writes'] for v in outputs],[[2],[5]])

    def test_generated_graph_is_resolvable_and_complete(self):
        graph=json.loads((HERE/'dist/graph.json').read_text());sources=json.loads((HERE/'dist/sources.json').read_text())
        files={f['id']:f for f in graph['files']};functions={f['id']:f for file in files.values() for f in file['functions']}
        self.assertEqual(set(files),set(sources));self.assertGreater(len(files),130)
        self.assertIn('tools/pos_sim/kos_script_runtime.py',files);self.assertIn('tests/test_pdi.py',files)
        for e in graph['edges']:
            self.assertIn(e['source'],files);self.assertIn(e['target'],files)
        for file in files.values():
            self.assertNotIn('/results/',file['id']);self.assertNotIn('code-atlas/',file['id'])
            for f in file['functions']:
                self.assertGreaterEqual(f['line'],1);self.assertLessEqual(f['endLine'],file['lines'])
            for c in file['calls']:
                if 'target' in c:self.assertIn(c['target'],functions)
        self.assertEqual(graph['warnings'],[])

class CaptureTest(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
        self.output=Path(self.tmp.name)/'trace.json';self.graph_path=Path(self.tmp.name)/'graph.json'
        self.graph_path.write_text(json.dumps({'fingerprint':'fixture','files':[{'language':'KerboScript','functions':[
            {'name':'outer_probe','id':'outer','file':'probe.ks','line':1,'params':['amount']},
            {'name':'inner_probe','id':'inner','file':'probe.ks','line':2,'params':['value']},
        ]}]}))
        self.runtime=Runtime('function outer_probe { parameter amount. local result is inner_probe(amount). return result. } function inner_probe { parameter value. return value*2. }')

    def test_observer_preserves_results_scheduler_and_nested_stack(self):
        expected,baseline=self.runtime.call_timed('outer_probe',6,ipu=2000,tick_seconds=.02)
        with CodeTrace(self.output,graph_path=self.graph_path) as capture:
            result,observed=self.runtime.call_timed('outer_probe',6,ipu=2000,tick_seconds=.02)
        self.assertEqual(expected,result);self.assertEqual(baseline,observed)
        self.assertEqual([e['type'] for e in capture.events],['call','call','return','return'])
        self.assertEqual(capture.events[0]['vars'],{'amount':6})
        self.assertEqual(capture.events[-1]['vars']['result'],12)
        self.assertEqual(capture.events[-1]['result'],12)
        self.assertIsNone(sys.getprofile());self.assertTrue(self.output.exists())

    def test_partial_capture_is_reported(self):
        with CodeTrace(self.output,graph_path=self.graph_path,max_events=1) as capture:self.runtime.call('outer_probe',2)
        self.assertTrue(capture.truncated);self.assertEqual(len(capture.events),1)
        self.assertTrue(json.loads(self.output.read_text())['truncated'])

    def test_failure_is_saved_and_propagated(self):
        with self.assertRaisesRegex(ValueError,'probe failure'):
            with CodeTrace(self.output,graph_path=self.graph_path):raise ValueError('probe failure')
        self.assertEqual(json.loads(self.output.read_text())['error'],'probe failure')
        self.assertIsNone(sys.getprofile())

    def test_bundled_probe_has_balanced_observed_calls(self):
        trace=json.loads((HERE/'dist/probe-trace.json').read_text());stack=[];clock=-1
        for event in trace['events']:
            self.assertGreaterEqual(event['time'],clock);clock=event['time']
            if event['type']=='call':stack.append(event['node'])
            else:self.assertEqual(stack.pop(),event['node'])
        self.assertEqual(stack,[]);self.assertFalse(trace['truncated']);self.assertEqual(trace['unmappedCalls'],{})
        self.assertTrue(any(e.get('vars',{}).get('desired_vs') is not None for e in trace['events']))

if __name__=='__main__':unittest.main(verbosity=2)
