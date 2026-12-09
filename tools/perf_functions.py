"""Generate passive kOS benchmarks from actual library bodies; local tooling."""
from pathlib import Path
import re
import json
import sys

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / 'Script/Libraries'
FILES = {'math': LIB/'lib_math.ks', 'nav': LIB/'lib_navigation.ks', 'aero': LIB/'lib_aerostr.ks', 'ball': LIB/'lib_navball.ks'}

def extract(source, name):
    start = re.search(r'(?im)^function\s+'+name+r'\s*\{', source)
    depth = 1
    for token in re.finditer(r'//[^\n]*|"[^"\n]*"|[{}]', source[start.end():]):
        depth += (token[0]=='{')-(token[0]=='}')
        if depth == 0:
            return source[start.start():start.end()+token.end()]
    raise ValueError(name)

SPECS = {}
def add(group, name, args, cases, transform, count=2000, kind='scalar'):
    original = extract(FILES[group].read_text(encoding='utf-8'), name)
    candidate = transform(original)
    SPECS[name] = dict(group=group, args=args, cases=cases, original=original,
                       candidate=candidate, count=count, kind=kind)

def replace_body(body):
    return lambda source: source[:source.index('{')+1]+'\n'+body+'\n}'

add('math','positive_difference',2,
    'list(list(0,0),list(-12,30),list(1e12,-1e12),list(0.125,0.25))',
    replace_body('parameter value1,value2. return abs(value1-value2).'))
add('math','vecYZ',1,
    'list(list(v(0,0,0)),list(v(1,2,3)),list(v(-123.4,0.125,1000000)))',
    replace_body('parameter input. return v(input:x,input:z,input:y).'),kind='vector')
add('math','time_to_alt',3,
    'list(list(0,0,100),list(0,10,100),list(100,-10,0),list(100,10,0),list(0,-10,100),list(100,2,100))',
    replace_body('parameter cur_alt,vv_dot,tgt_alt.\nif vv_dot = 0 or (tgt_alt > cur_alt and vv_dot < 0) or (tgt_alt < cur_alt and vv_dot > 0) { return 0. }\nreturn (tgt_alt-cur_alt)/vv_dot.'))

def avg_candidate(source):
    return '''function avg {
parameter a is list(), weight is "none".
local sum is 0.
local count is 0.
if weight = "none" {
  for b in range(0,a:length-1) { set sum to sum+a[b]. }
  set count to max(0,a:length-1).
} else {
  for b in range(0,a:length-1) {
    set sum to sum+a[b]*weight[b].
    set count to count+weight[b].
  }
}
return sum/count.
}'''
add('math','avg',2,
    'list(list(list(1,2,3,4,5),"none"),list(list(-1,2,-3,4),list(1,2,3,4)),list(list(0.1,0.2,0.3),"none"))',avg_candidate)

def geo_candidate(source):
    source=source.replace('    local new_lat is', '''    local sin_start is sin(start_lat).
    local cos_start is cos(start_lat).
    local sin_arc is sin(angular_deg).
    local cos_arc is cos(angular_deg).
    local new_lat is''')
    # Preserve expression order; only identical trig terms change.
    tail=source.index('    local new_lat is')
    return source[:tail]+source[tail:].replace('sin(start_lat)','sin_start').replace('cos(start_lat)','cos_start').replace('sin(angular_deg)','sin_arc').replace('cos(angular_deg)','cos_arc')
geo_cases='list(list(latlng(0,0),90,10000),list(latlng(89,179),270,12345),list(latlng(-45,-179),12.5,-100),list(latlng(10,20),0,0))'
add('nav','get_geoposition_along_heading',3,geo_cases,geo_candidate,1000,'geo')
add('nav','heading_between',2,
    'list(list(latlng(0,0),latlng(0,0)),list(latlng(0,179),latlng(2,-179)),list(latlng(-45,10),latlng(70,-140)),list(latlng(89,180),latlng(88,-180)))',
    lambda s:s.replace('    local bearing_y is','    local cos_target is cos(target_position:lat).\n    local bearing_y is').replace('sin(delta_lng)*cos(target_position:lat)','sin(delta_lng)*cos_target').replace('sin(current_position:lat)*cos(target_position:lat)','sin(current_position:lat)*cos_target'),1000)

GS='lex("angle1",0.3,"angle2",0.0524,"preflare_start",2000,"preflare_end",500,"target1",0,"shallow_aimpoint",300)'
glide_cases='list('+','.join(f'list({d},100,bench_gs)' for d in [-100,0,499,500,501,750,1250,1999,2000,3000])+')'
def profile_candidate(s):
    s=s.replace('    local profile_height is','    local t_squared is t^2.\n    local t_cubed is t^3.\n    local profile_height is')
    i=s.index('    local profile_height is')
    return s[:i]+s[i:].replace('t^2','t_squared').replace('t^3','t_cubed')
add('aero','calculate_glideslope_profile',3,glide_cases,profile_candidate,1000,'profile')
def altitude_candidate(s):
    p=extract(FILES['aero'].read_text(encoding='utf-8'),'calculate_glideslope_profile')
    p=p.replace('function calculate_glideslope_profile','function calculate_glideslope_alt')
    p=re.sub(r'return lex\(\s*"altitude",([^\n]+),\s*"gradient",steep_gradient,\s*"region","steep"\s*\)\.',r'return \1.',p)
    p=re.sub(r'return lex\(\s*"altitude",([^\n]+),\s*"gradient",shallow_gradient,\s*"region","shallow"\s*\)\.',r'return \1.',p)
    p=p[:p.index('    local altitude_derivative is')]+'    return profile_height+rnw_alt.\n}'
    return p
add('aero','calculate_glideslope_alt',3,glide_cases,altitude_candidate,1000)
add('aero','calculate_distance_from_alt',3,
    'list('+','.join(f'list({a},100,bench_gs)' for a in [90,100,142,200,300,450,650,1000])+')',
    lambda s:s.replace('calculate_glideslope_alt(', 'bench_candidate_calculate_glideslope_alt('),100)

add('math','time_to_pos',3,
    'list(list(latlng(0,0),latlng(1,1),0),list(latlng(0,0),latlng(1,1),100),list(latlng(2,2),latlng(2,2),10))',
    lambda s:s.replace('  local distance to', '  if gs = 0 { return 0. }\n  local distance to').replace('if gs = 0 or distance = 0', 'if distance = 0'),1000)

def pointing_candidate(s):
    # Avoid computing a default facing/velocity vector when thing supplies one.
    return re.sub(r'  local pointing is ([^;\n]+)\.\s*(?://[^\n]*\n\s*)?if not thing:istype\("string"\) \{\s*set pointing to type_to_vector\(ves,thing\)\.\s*\}',
        r'  local pointing is 0.\n  if thing:istype("string") {\n    set pointing to \1.\n  } else {\n    set pointing to type_to_vector(ves,thing).\n  }',s,flags=re.I)

for name in ['compass_for','compass_for_prograde','pitch_for','pitch_for_prograde']:
    add('ball',name,2,'list(list(bench_vessel,"default"),list(bench_vessel,v(1,2,3)),list(bench_vessel,v(-2,0,7)),list(bench_vessel,r(20,40,60)))',pointing_candidate,1000)

add('aero','calc_vvdot',4,'list(list(1000,100,200,100),list(0,100,0,100),list(100,0,100,0),list(-100,50,0,100))',
    lambda s:s.replace('    local vvdot is (t_alt - alt_) / t.\n    return vvdot.','    return (t_alt - alt_) / t.'),2000)
add('nav','calc_turn_radius',4,'list(list(latlng(0,0),0,latlng(1,1),0),list(latlng(0,0),10,latlng(2,3),90),list(latlng(0,179),350,latlng(1,-179),10))',
    lambda s:s.replace('    local turn_radius is distance / denom.\n    return turn_radius.','    return distance / denom.'),1000)
add('math','rodrigues',4,'list(list(v(1,2,3),v(0,1,0),30,0),list(v(-2,5,1),v(1,1,1),-90,0),list(v(0,0,0),v(0,0,0),20,0))',
    lambda s:s.replace('RETURN inVector*COS(alph) + CROSS(zvec, inVector)*SIN(alph) + zvec*VDOT(zvec, inVector)*(1-COS(alph)).',
        'LOCAL cos_alph IS COS(alph).\n\t\tRETURN inVector*cos_alph + CROSS(zvec, inVector)*SIN(alph) + zvec*VDOT(zvec, inVector)*(1-cos_alph).'),2000,'vector')
add('ball','compass_and_pitch_for',2,'list(list(bench_vessel,"default"),list(bench_vessel,v(1,2,3)),list(bench_vessel,v(-2,0,7)),list(bench_vessel,r(20,40,60)))',
    lambda s:s.replace('  local east is east_for(ves).','  local north_vector is ves:north:vector.\n  local up_vector is ves:up:vector.\n  local east is vcrs(up_vector,north_vector).').replace('vdot(ves:north:vector, pointing)','vdot(north_vector, pointing)').replace('vdot(ves:up:vector, pointing)','vdot(up_vector, pointing)'),1000,'pair')

def extra_cases(name):
    rows=[]
    for i in range(64):
        a=(i*137 % 1021-510)/7
        b=(i*79 % 997-498)/11
        if name=='positive_difference': rows.append(f'list({a:.16g},{b:.16g})')
        if name=='vecYZ': rows.append(f'list(v({a:.16g},{b:.16g},{a-b:.16g}))')
        if name=='time_to_alt': rows.append(f'list({a:.16g},{(i%9)-4},{b:.16g})')
        if name=='avg': rows.append(f'list(list({a:.16g},{b:.16g},0,7,-2),'+('"none"' if i%2 else 'list(1,3,2,0,7)')+')')
        if name=='get_geoposition_along_heading': rows.append(f'list(latlng({i*17%179-89},{i*31%359-179}),{i*43%720-360},{i*12345-100000})')
        if name=='heading_between': rows.append(f'list(latlng({i*17%179-89},{i*31%359-179}),latlng({i*29%179-89},{i*53%359-179}))')
        varied_gs=f'lex("angle1",{0.2+i*.001:.16g},"angle2",{.03+i*.0005:.16g},"preflare_start",{1000+i%10*100},"preflare_end",{100+i%5*50},"target1",{i*3},"shallow_aimpoint",{200+i*2})'
        if name in ['calculate_glideslope_profile','calculate_glideslope_alt']: rows.append(f'list({i*49-100},{i*5-10},{varied_gs})')
        if name=='calculate_distance_from_alt': rows.append(f'list({i*13-20},{i*5-10},{varied_gs})')
        if name=='time_to_pos': rows.append(f'list(latlng({i%80},0),latlng({i%80+1},2),{i%11*10})')
        if name=='calc_vvdot': rows.append(f'list({i*100-200},{i%11*20},{i*13},{i*7})')
        if name=='calc_turn_radius': rows.append(f'list(latlng({i%80},0),{i*7%360},latlng({i%80+1},2),{i*13%360})')
        if name=='rodrigues': rows.append(f'list(v({a:.16g},{b:.16g},1),v({i%3},1,{i%7}),{i*7-180},0)')
        if name=='compass_and_pitch_for': rows.append(f'list(bench_vessel,v({a:.16g},{b:.16g},1))')
    return 'list('+','.join(rows)+')' if rows else None

def generate(names=None,verify=False):
    out=['// Passive synthetic function benchmark; no control or flight execution.',
         'if defined dap or defined main_step or defined AVES { print "Benchmark needs a fresh idle CPU; reboot first.". until false { wait 1. } }',
         'set CONFIG:IPU to 2000.',
         'RUNONCEPATH("0:/Libraries/lib_math.ks").',
         'RUNONCEPATH("0:/Libraries/lib_navigation.ks").',
         'RUNONCEPATH("0:/Libraries/lib_aerostr.ks").',
         'RUNONCEPATH("0:/Libraries/lib_navball.ks").',
         'local bench_vessel is lex("facing",r(10,20,30),"velocity",lex("surface",v(100,200,300)),"north",r(0,0,0),"up",r(90,0,0)).',
         'local bench_gs is '+GS+'.',
         'global AVES is lex("TEAM_vvdot_t",5).',
         'local bench_log is "0:/pos_function_bench_20261106.log".',
         'log "START|"+time:seconds to bench_log.']
    for name,spec in SPECS.items():
        for variant in ['original','candidate']:
            body=spec[variant]
            if variant=='original':
                body=body.replace('calculate_glideslope_profile(', 'bench_original_calculate_glideslope_profile(').replace('calculate_glideslope_alt(', 'bench_original_calculate_glideslope_alt(')
            body=re.sub(r'(?i)(function\s+)'+name+r'\b',r'\1bench_'+variant+'_'+name,body,count=1)
            out.append(body)
        for variant in ['original','candidate','production']:
            callee=name if variant=='production' else 'bench_'+variant+'_'+name
            call=callee+'('+','.join('bench_case['+str(i)+']' for i in range(spec['args']))+')'
            out.append('function bench_run_'+variant+'_'+name+' { parameter bench_case. return '+call+'. }')
    out += ['''function bench_equal {
parameter left_value,right_value,value_kind.
if value_kind = "vector" { return left_value:x = right_value:x and left_value:y = right_value:y and left_value:z = right_value:z. }
if value_kind = "geo" { return left_value:lat = right_value:lat and left_value:lng = right_value:lng. }
if value_kind = "profile" { return left_value["altitude"] = right_value["altitude"] and left_value["gradient"] = right_value["gradient"] and left_value["region"] = right_value["region"]. }
if value_kind = "pair" { return left_value[0] = right_value[0] and left_value[1] = right_value[1]. }
return left_value = right_value.
}''', '''function bench_measure {
parameter callback,bench_cases,bench_count,bench_name,bench_variant,bench_round,bench_log.
local bench_value is 0.
local bench_start is time:seconds.
for bench_index in range(0,bench_count) { set bench_value to callback(bench_cases[mod(bench_index,bench_cases:length)]). }
local bench_end is time:seconds.
log "TIME|"+bench_name+"|"+bench_variant+"|"+bench_round+"|"+bench_count+"|"+(bench_end-bench_start) to bench_log.
}''']
    for name,spec in SPECS.items():
        if names and name not in names: continue
        out += ['{',f'print "Checking {name}".',f'local bench_cases is {spec["cases"]}.','local bench_errors is 0.','local bench_production_errors is 0.',
                *(['for extra_case in '+extra_cases(name)+' { bench_cases:add(extra_case). }'] if verify and extra_cases(name) else []),
                'for bench_case in bench_cases {',
                f'local expected_value is bench_run_original_{name}(bench_case).',
                f'if not bench_equal(expected_value,bench_run_candidate_{name}(bench_case),"{spec["kind"]}") {{ set bench_errors to bench_errors+1. }}',
                f'if not bench_equal(expected_value,bench_run_production_{name}(bench_case),"{spec["kind"]}") {{ set bench_production_errors to bench_production_errors+1. }}','}',
                f'log "CHECK|{name}|"+bench_cases:length+"|"+bench_errors+"|"+bench_production_errors to bench_log.',
                'for bench_round in list(1,2,3) {',
                f'if bench_round = 2 {{ bench_measure(bench_run_candidate_{name}@,bench_cases,{spec["count"]},"{name}","candidate",bench_round,bench_log). }}',
                f'bench_measure(bench_run_original_{name}@,bench_cases,{spec["count"]},"{name}","original",bench_round,bench_log).',
                f'if bench_round <> 2 {{ bench_measure(bench_run_candidate_{name}@,bench_cases,{spec["count"]},"{name}","candidate",bench_round,bench_log). }}',
                '}', '}']
    if '--production' in sys.argv and (not names or 'avg' in names):
        for variant,callee in [('original','bench_original_avg'),('production','avg')]:
            out.append('''{
local mutable_samples is list().
for sample_index in range(0,4000) { mutable_samples:add(1). }
local appended_sample is false.
local append_deadline is time:seconds+0.06.
when time:seconds > append_deadline then {
    mutable_samples:add(1).
    set appended_sample to true.
}
local mutable_result is '''+callee+'''(mutable_samples,"none").
log "MUTATION|'''+variant+'''|"+appended_sample+"|"+mutable_samples:length+"|"+mutable_result to bench_log.
}''')
    out+=['log "DONE|"+time:seconds to bench_log.','print "FUNCTION BENCHMARK DONE".']
    if '--production' in sys.argv:
        out=[s.replace('bench_measure(bench_run_candidate_', 'bench_measure(bench_run_production_').replace(',"candidate",bench_round,bench_log)', ',"production",bench_round,bench_log)') for s in out]
        out.insert(5,'RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").')
    (ROOT/'Script/POS_FUNCTION_BENCH.ks').write_text('\n\n'.join(out)+'\n',encoding='utf-8')
    if '--baseline' not in sys.argv:
        (ROOT/'tools/perf_candidates.json').write_text(json.dumps(SPECS,indent=2),encoding='utf-8')

if __name__=='__main__':
    if '--baseline' in sys.argv:
        SPECS=json.loads((ROOT/'tools/perf_candidates.json').read_text(encoding='utf-8'))
    names=sys.argv[sys.argv.index('--names')+1].split(',') if '--names' in sys.argv else None
    generate(names,verify='--verify' in sys.argv)
