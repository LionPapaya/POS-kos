"""Passive call/return observer for the existing POS KerboScript interpreters.

Use CodeTrace as a context manager around a normal workload. This does not
patch guidance, the host, scheduler, flight logger, or physics. Python profiling
adds desktop wall-clock overhead; simulated opcode timing is unchanged.
"""
from collections import defaultdict
import json
import math
from pathlib import Path
import sys
import time

HERE=Path(__file__).resolve().parent

def snapshot(value,depth=0):
    if value is None or isinstance(value,(str,bool,int)):return value
    if isinstance(value,float):return round(value,6) if math.isfinite(value) else str(value)
    if all(hasattr(value,k) for k in ('x','y','z')):
        return {k:round(float(getattr(value,k)),5) for k in ('x','y','z')}
    if depth>1:return f'<{type(value).__name__}>'
    if isinstance(value,dict):return {str(k):snapshot(v,depth+1) for k,v in list(value.items())[:40] if not callable(v)}
    if isinstance(value,(list,tuple)):return [snapshot(v,depth+1) for v in value[:16]]
    return f'<{type(value).__name__}>'

class CodeTrace:
    def __init__(self,output,name='Recorded execution',description='',max_events=4000,graph_path=None):
        self.output=Path(output);self.name=name;self.description=description;self.max_events=max_events
        self.graph=json.loads(Path(graph_path or HERE/'dist/graph.json').read_text())
        self.functions=defaultdict(list)
        for file in self.graph['files']:
            if file['language']=='KerboScript':
                for f in file['functions']:self.functions[f['name'].lower()].append(f)
        self.events=[];self.unmapped=defaultdict(int);self.truncated=False;self.label='';self.error=None

    def _profile(self,frame,event,arg):
        if event not in ('call','return') or frame.f_code.co_name!='call' or 'body' not in frame.f_code.co_freevars:return
        path=frame.f_code.co_filename.replace('\\','/')
        if not path.endswith(('/tools/pos_sim/kos_runtime.py','/tools/pos_sim/kos_script_runtime.py')):return
        name=frame.f_locals.get('name','');matches=self.functions.get(name,[])
        if len(matches)!=1:
            if event=='call':self.unmapped[str(name)]+=1
            return
        if len(self.events)>=self.max_events:self.truncated=True;return
        f=matches[0];runtime=frame.f_locals['self'];scope=frame.f_locals.get('scope',{})
        values={k:snapshot(v) for k,v in list(scope.items())[:60] if not callable(v)}
        if event=='call':
            args=frame.f_locals.get('args',())
            values={k:snapshot(v) for k,v in zip(f['params'],args)}
        row={'time':round(time.perf_counter()-self.started,6),'type':event,'function':name,'file':f['file'],'line':f['line'],'node':f['id'],'depth':len(runtime.function_stack)+1,'vars':values}
        if event=='return':row['result']=snapshot(arg)
        if self.label:row['probe']=self.label
        if runtime.scheduler is not None:row['simulationTime']=round(runtime.scheduler.elapsed,6)
        self.events.append(row)

    def __enter__(self):
        if sys.getprofile() is not None:raise RuntimeError('An existing Python profiler is active; refusing to replace it.')
        self.started=time.perf_counter();sys.setprofile(self._profile);return self

    def __exit__(self,kind,error,tb):
        sys.setprofile(None)
        self.error=str(error) if error else None
        payload={'schema':1,'kind':'recorded','name':self.name,'description':self.description,'clock':'wall seconds','fingerprint':self.graph['fingerprint'],'truncated':self.truncated,'error':self.error,'unmappedCalls':dict(self.unmapped),'events':self.events}
        self.output.parent.mkdir(parents=True,exist_ok=True);self.output.write_text(json.dumps(payload,separators=(',',':')))
        return False

