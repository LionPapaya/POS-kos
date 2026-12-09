#!/usr/bin/env python3
"""Capture actual interpreter calls and scopes without changing flight code.

This is a synthetic guidance probe, not a flight or physics simulation.
The same capture pattern can wrap a local Runtime workload. No logger is invoked.
"""
import json
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT))
from tools.pos_sim.kos_runtime import Runtime, Vec
from capture_execution import CodeTrace

def record():
    graph=json.loads((Path(__file__).parent/'dist/graph.json').read_text())
    lib=ROOT/'Script/Libraries/Poseidon_SSTO/PDI'
    runtime=Runtime((lib/'pdi_guidance.ks').read_text()+'\n'+(lib/'pdi_terminal.ks').read_text())
    path=Path(__file__).parent/'dist/probe-trace.json'
    description='Actual calls and scope snapshots from the repository’s pure KerboScript interpreter. Eight synthetic terminal-guidance inputs; this is not a flight simulation. Return snapshots contain final local variables. Source lines mark function declarations, not per-statement execution.'
    with CodeTrace(path,'PDI · recorded guidance probe',description) as capture:
        capture.label='Read production guidance defaults'
        config=runtime.call('pdi_defaults')
        for index,(distance,sink) in enumerate(((400,20),(300,15),(200,10),(120,7),(60,4),(25,2),(8,1),(1,.2))):
            capture.label=f'Terminal probe {index+1}/8 · offset {distance} m'
            runtime.call('pdi_terminal_command',Vec(0,distance,0),Vec(0,sink,0),Vec(1,0,0),30,1.63,2,config)
    print(json.dumps({'events':len(capture.events),'functions':len(set(e['node'] for e in capture.events)),'duration':capture.events[-1]['time'],'path':str(path)}))

if __name__=='__main__':record()
