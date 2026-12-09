#!/usr/bin/env python3
"""Build a portable source atlas. No flight code or historical logs are executed."""
from __future__ import annotations
import ast
import bisect
from collections import Counter, defaultdict
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
OUT = Path(__file__).parent / 'dist'
ROOTS = ('Script', 'tools', 'tests', 'support', '.githooks', '.github')
EXTS = {'.ks', '.py', '.js', '.mjs', '.ts', '.tsx', '.html', '.css', '.sh', '.yml', '.yaml'}
SKIP = {'__pycache__', 'results', 'node_modules', 'POS_calibration', 'POS_logs', '.git'}
TOKEN = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:""|\\.|[^"\\])*"|\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|\b[A-Za-z_][\w]*\b|[^\s]', re.M)

GROUPS = [
    ('programs', 'Flight programs', '#c9f56b', 'Launchers and mission orchestration'),
    ('guidance', 'Guidance & recovery', '#a394ff', 'Ascent, entry, descent and contingency'),
    ('control', 'Vehicle control', '#ffb57b', 'Autopilot, protection and craft configuration'),
    ('navigation', 'Navigation & orbits', '#73c9ff', 'Terrain, orbital mechanics and rendezvous'),
    ('interface', 'Flight interface', '#f5a0d4', 'In-game displays and local replay'),
    ('telemetry', 'Telemetry & evidence', '#64e0c5', 'Flight logging and evidence tooling'),
    ('math', 'Shared mathematics', '#e3d99c', 'Core numerical and steering libraries'),
    ('simulation', 'Offline simulation', '#768fff', 'Interpreter, independent physics and scenarios'),
    ('tests', 'Tests', '#8797ad', 'Executable regression and contract checks'),
    ('tooling', 'Developer tooling', '#bdac99', 'Build, validation and workflow utilities'),
]

def group_for(path):
    name = path.name.lower()
    s = path.as_posix().lower()
    if s.startswith('tests/'): return 'tests'
    if 'flight_log' in name or 'roll_archive' in name or name == 'logs.py': return 'telemetry'
    if re.search(r'(^|_)gui(?:_|\.|$)',name) or 'hud' in name or 'flight-replay' in s: return 'interface'
    if s.startswith('tools/pos_sim/'): return 'simulation'
    if s.startswith(('tools/', 'support/', '.github/', '.githooks/')): return 'tooling'
    if 'craft_' in name or name in {'control.ks', 'lib_aerostr.ks', 'lib_vacstr.ks'}: return 'control'
    if '/pdi/' in s or any(x in name for x in ('entry', 'ascent', 'contingency', 'recovery', 'terminal_route', 'deorbit')): return 'guidance'
    if '/rsvp/' in s or any(x in name for x in ('navigation', 'orbital', 'rendezvous', 'location')): return 'navigation'
    if 'lib_' in name: return 'math'
    return 'programs'

def discover():
    paths = []
    for base in ROOTS:
        for path in (ROOT / base).rglob('*'):
            rel = path.relative_to(ROOT)
            if not path.is_file() or any(p in SKIP for p in rel.parts): continue
            if path.suffix in EXTS or (not path.suffix and path.read_bytes()[:2] == b'#!'):
                paths.append(rel)
    return sorted(paths)

def make_function(file, name, line, end, kind='function'):
    return {'id': f'{file}::{name}@{line}', 'name': name, 'line': line, 'endLine': end, 'kind': kind, 'file': file, 'params': [], 'calls': []}

def parse_kos(file, source):
    lines = source.splitlines()
    offsets = [m.start() for m in re.finditer('\n', source)]
    tokens = [(m.group(), bisect.bisect_left(offsets, m.start()) + 1, m.start()) for m in TOKEN.finditer(source) if not m.group().startswith(('//', '/*'))]
    values = [t[0].lower() for t in tokens]
    functions, variables, calls, imports = [], [], [], []
    stack, braces = [], {}
    for i, (token, _, _) in enumerate(tokens):
        if token == '{': stack.append(i)
        elif token == '}' and stack: braces[stack.pop()] = i
    spans = []
    for i, token in enumerate(values):
        if token == 'function' and i + 2 < len(tokens):
            opening = i + 2
            if values[opening] != '{': continue
            closing = braces.get(opening, opening)
            f = make_function(file, tokens[i+1][0], tokens[i][1], tokens[closing][1])
            functions.append(f); spans.append((opening, closing, f))
        # kOS stores many callable delegates as lexicon fields (dap:setup()).
        elif token == 'add' and i >= 2 and i + 5 < len(tokens):
            if values[i-1] == ':' and values[i+1] == '(' and values[i+2].startswith('"') and values[i+3] == ',' and values[i+4] == '{':
                opening = i + 4; closing = braces.get(opening, opening)
                owner = tokens[i-2][0]; key = tokens[i+2][0].strip('"')
                f = make_function(file, f'{owner}:{key}', tokens[i][1], tokens[closing][1], 'delegate')
                functions.append(f); spans.append((opening, closing, f))
    def owner(index):
        matches = [s for s in spans if s[0] <= index <= s[1]]
        return min(matches, key=lambda s:s[1]-s[0])[2] if matches else None
    for i, token in enumerate(values):
        if token in {'global', 'local'} and i+2 < len(tokens) and re.match(r'^\w+$', values[i+1]) and values[i+2] in {'is', 'to'}:
            f = owner(i)
            initial = lines[tokens[i][1]-1].strip()
            variables.append({'name': tokens[i+1][0], 'line': tokens[i][1], 'kind': token, 'scope': f['id'] if f else file, 'initial': initial[:220]})
        if token == 'parameter':
            j = i+1; expect = True; depth=0
            while j < len(tokens) and (values[j] != '.' or depth):
                if expect and re.match(r'^[A-Za-z_]\w*$', values[j]):
                    f = owner(j); name=tokens[j][0]
                    variables.append({'name':name,'line':tokens[j][1],'kind':'parameter','scope':f['id'] if f else file,'initial':''})
                    if f: f['params'].append(name)
                    expect=False
                if values[j] in {'(','[','{'}:depth+=1
                if values[j] in {')',']','}'}:depth-=1
                if values[j] == ',' and depth==0: expect=True
                j+=1
        if token in {'runpath', 'runoncepath'} and i+2<len(tokens) and values[i+1]=='(' and values[i+2].startswith('"'):
            target = tokens[i+2][0].strip('"').replace('0:/','Script/').lstrip('/')
            imports.append({'path':target,'line':tokens[i][1],'kind':'load','once':token=='runoncepath'})
        if token not in {'if','until','while','and','or','not','return','set','for'} and re.match(r'^[a-z_]\w*$', token) and i+1<len(tokens) and values[i+1]=='(':
            if i and values[i-1] in {'function'}: continue
            name = tokens[i][0]
            if i>1 and values[i-1]==':': name=tokens[i-2][0]+':'+name
            f=owner(i)
            calls.append({'name':name,'line':tokens[i][1],'from':f['id'] if f else file,'suffix':bool(i and values[i-1]==':')})
    # References are source positions, not claimed runtime values. Track field writes too.
    refs=defaultdict(list); writes=defaultdict(list)
    for i,(value,line,_) in enumerate(tokens):
        if re.match(r'^\w+$',value) and not (i and values[i-1]==':'):
            f=owner(i); refs[value.lower()].append((line, f['id'] if f else file))
        if values[i]=='set' and i+1<len(tokens):
            f=owner(i);writes[values[i+1]].append((tokens[i+1][1],f['id'] if f else file))
    for v in variables:
        v['references']=sorted({line for line,scope in refs[v['name'].lower()] if v['kind']=='global' or scope==v['scope']})
        v['writes']=sorted({line for line,scope in writes[v['name'].lower()] if v['kind']=='global' or scope==v['scope']})[:100];v['references']=v['references'][:100]
    fields=[]
    for i,t in enumerate(values):
        if t=='add' and i>1 and i+2<len(tokens) and values[i-1]==':' and values[i+2].startswith('"'):
            fields.append({'name':tokens[i-2][0]+':'+tokens[i+2][0].strip('"'),'line':tokens[i][1],'kind':'field','scope':file,'initial':lines[tokens[i][1]-1].strip()[:220], 'references':[], 'writes':[]})
    return functions, variables+fields, calls, imports

def parse_python(file,source):
    tree=ast.parse(source);functions=[];variables=[];calls=[];imports=[];stack=[];refs=defaultdict(list);writes=defaultdict(list)
    class Visitor(ast.NodeVisitor):
        def visit_FunctionDef(self,node):
            name='.'.join([s['name'].split('.')[-1] for s in stack]+[node.name])
            f=make_function(file,name,node.lineno,node.end_lineno,'async function' if isinstance(node,ast.AsyncFunctionDef) else 'function')
            f['params']=[a.arg for a in node.args.posonlyargs+node.args.args+node.args.kwonlyargs]
            functions.append(f);stack.append(f)
            for name in f['params']: variables.append({'name':name,'line':node.lineno,'kind':'parameter','scope':f['id'],'initial':''})
            self.generic_visit(node);stack.pop()
        visit_AsyncFunctionDef=visit_FunctionDef
        def visit_ClassDef(self,node):
            f=make_function(file,node.name,node.lineno,node.end_lineno,'class');functions.append(f)
            stack.append(f);self.generic_visit(node);stack.pop()
        def visit_Call(self,node):
            name=ast.unparse(node.func)
            calls.append({'name':name,'line':node.lineno,'from':stack[-1]['id'] if stack else file,'suffix':isinstance(node.func,ast.Attribute)})
            self.generic_visit(node)
        def visit_Import(self,node):
            for alias in node.names: imports.append({'path':alias.name,'line':node.lineno,'kind':'import'})
        def visit_ImportFrom(self,node):
            imports.append({'path':'.'*node.level+(node.module or ''),'line':node.lineno,'kind':'import'})
        def visit_Name(self,node):
            scope=stack[-1]['id'] if stack else file
            refs[node.id].append((node.lineno,scope))
            if isinstance(node.ctx,ast.Store):
                writes[node.id].append((node.lineno,scope))
                variables.append({'name':node.id,'line':node.lineno,'kind':'local' if stack else 'module','scope':scope,'initial':source.splitlines()[node.lineno-1].strip()[:220]})
        def visit_Attribute(self,node):
            name=ast.unparse(node);scope=stack[-1]['id'] if stack else file
            refs[name].append((node.lineno,scope))
            if isinstance(node.ctx,ast.Store):
                writes[name].append((node.lineno,scope))
                variables.append({'name':name,'line':node.lineno,'kind':'field','scope':scope,'initial':source.splitlines()[node.lineno-1].strip()[:220]})
            self.generic_visit(node)
    Visitor().visit(tree)
    seen=set();unique=[]
    for v in variables:
        key=(v['scope'],v['name'])
        if key in seen: continue
        seen.add(key)
        v['references']=sorted({line for line,scope in refs[v['name']] if v['kind'] in {'module','field'} or scope==v['scope']})[:100]
        v['writes']=sorted({line for line,scope in writes[v['name']] if v['kind'] in {'module','field'} or scope==v['scope']})[:100];unique.append(v)
    return functions,unique,calls,imports

def parse_web(file,source):
    functions=[];variables=[];calls=[];imports=[]
    # Shallow fallback for the existing HTML replay; explicitly reported as lexical.
    clean=re.sub(r'/\*[\s\S]*?\*/|//[^\n]*',lambda m:'\n'*m.group().count('\n'),source)
    for m in re.finditer(r'\bfunction\s+([\w$]+)\s*\(([^)]*)\)',clean):
        line=clean.count('\n',0,m.start())+1
        f=make_function(file,m[1],line,line,'function (lexical)');f['params']=[p.strip() for p in m[2].split(',') if p.strip()];functions.append(f)
    for m in re.finditer(r'\b(const|let|var)\s+([\w$]+)\s*=',clean):
        line=clean.count('\n',0,m.start())+1
        variables.append({'name':m[2],'kind':m[1],'line':line,'scope':file,'initial':source.splitlines()[line-1].strip()[:220],'references':[],'writes':[]})
    return functions,variables,calls,imports

def build():
    files=[];sources={};all_functions=[];warnings=[]
    for path in discover():
        file=path.as_posix();source=(ROOT/path).read_text(encoding='utf-8-sig',errors='replace');sources[file]=source
        language='KerboScript' if path.suffix=='.ks' else 'Python' if path.suffix=='.py' or source.startswith('#!/usr/bin/env python') else 'Web' if path.suffix in {'.html','.js','.ts','.tsx','.css'} else 'Configuration'
        try:
            functions,variables,calls,imports=(parse_kos if language=='KerboScript' else parse_python if language=='Python' else parse_web)(file,source)
        except (SyntaxError,ValueError) as e:
            warnings.append(f'{file}: {e}');functions,variables,calls,imports=[],[],[],[]
        f={'id':file,'name':path.name,'group':group_for(path),'language':language,'lines':len(source.splitlines()),'bytes':len(source.encode()),'functions':functions,'variables':variables,'calls':calls,'imports':imports,'analysis':'AST' if language=='Python' else 'tokenized static' if language=='KerboScript' else 'lexical'}
        files.append(f);all_functions.extend(functions)
    by_name=defaultdict(list);by_file={f['id']:f for f in files}
    for f in all_functions:
        by_name[f['name'].lower()].append(f)
        short=re.split(r'[.:]',f['name'])[-1].lower()
        if short!=f['name'].lower():by_name[short].append(f)
    lower_files={f.lower():f for f in sources};edges={};resolved=0;unresolved=0
    def edge(a,b,kind,line,origin=None):
        if a==b:return
        key=(a,b,kind)
        if key not in edges:edges[key]={'source':a,'target':b,'kind':kind,'count':0,'lines':[]}
        e=edges[key];e['count']+=1
        if len(e['lines'])<16:e['lines'].append(line)
    for file in files:
        for imp in file['imports']:
            target=lower_files.get(imp['path'].lower())
            if not target:
                candidate=imp['path'].replace('.','/')
                for variant in (candidate+'.py',candidate+'/__init__.py',str(Path(file['id']).parent/(candidate+'.py'))):
                    if variant in by_file:target=variant;break
            if target:imp['target']=target;edge(file['id'],target,'load' if imp['kind']=='load' else 'import',imp['line'])
        for call in file['calls']:
            name=call['name'].lower();candidates=by_name.get(name,[])
            if not candidates and '.' in name:candidates=by_name.get(name.split('.')[-1],[])
            local=[f for f in candidates if f['file']==file['id']]
            if local:candidates=local
            elif file['language']=='Python':
                imported={i.get('target') for i in file['imports']}
                candidates=[f for f in candidates if f['file'] in imported]
            if len(candidates)==1:
                f=candidates[0];call['target']=f['id'];call['targetFile']=f['file'];call['confidence']='static'
                edge(file['id'],f['file'],'call',call['line']);resolved+=1
            else:
                call['confidence']='ambiguous' if candidates else 'builtin / dynamic';unresolved+=1
            for f in file['functions']:
                if f['id']==call['from']: f['calls'].append({k:v for k,v in call.items() if k!='from'});break
    # Cross-file global references: association edges, never represented as calls.
    globals_by_name=defaultdict(list)
    for file in files:
        if file['language']=='KerboScript':
            for v in file['variables']:
                if v['kind']=='global': globals_by_name[v['name'].lower()].append(file['id'])
    for file in files:
        if file['language']!='KerboScript':continue
        clean=re.sub(r'//[^\n]*|"(?:""|[^\"])*"','',sources[file['id']])
        words=set(re.findall(r'\b[A-Za-z_]\w*\b',clean.lower()))
        counts=Counter()
        for word in words:
            targets=set(globals_by_name.get(word,[]))
            if len(targets)==1:
                target=next(iter(targets))
                if target!=file['id']:counts[target]+=1
        for target,count in counts.items():
            edge(file['id'],target,'state',0);edges[(file['id'],target,'state')]['count']=count
    try:commit=subprocess.check_output(['git','rev-parse','--short','HEAD'],cwd=ROOT,text=True).strip()
    except subprocess.CalledProcessError:commit='working tree'
    graph={'schema':1,'repository':'POS-kos','commit':commit,'generatedAt':datetime.now(timezone.utc).isoformat(),'fingerprint':hashlib.sha256(''.join(sources.values()).encode()).hexdigest()[:12], 'groups':[dict(zip(('id','name','color','description'),g)) for g in GROUPS], 'files':files,'edges':list(edges.values()),'stats':{'files':len(files),'functions':len(all_functions),'variables':sum(len(f['variables']) for f in files),'lines':sum(f['lines'] for f in files),'resolvedCalls':resolved,'unresolvedCalls':unresolved}, 'warnings':warnings,'limitations':['Static calls show possible relationships; branches, dynamic delegates, built-ins and suffix dispatch can be unresolved.','Python uses AST; KerboScript uses comment/string-aware tokenization; web assets use lexical indexing.','Shared-state edges identify references to a uniquely declared cross-file global, not runtime data flow.','Generated visualization, assets, historical logs, fixtures, calibration exports, caches and simulator results are excluded. Local ignored code is included.']}
    OUT.mkdir(exist_ok=True)
    (OUT/'graph.json').write_text(json.dumps(graph,separators=(',',':')))
    (OUT/'sources.json').write_text(json.dumps(sources,separators=(',',':')))
    print(json.dumps({'stats':graph['stats'],'edges':len(edges),'warnings':warnings,'fingerprint':graph['fingerprint']}))
    return graph

if __name__=='__main__':build()
