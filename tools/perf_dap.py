"""Build passive DAP command benchmarks from current .ks source bodies."""
from pathlib import Path
import re,json,sys

ROOT=Path(__file__).resolve().parents[1]
LIB=ROOT/'Script/Libraries'
PATHS={'math':LIB/'lib_math.ks','aero':LIB/'lib_aerostr.ks',
       'control':LIB/'Poseidon_SSTO/control.ks','nominal':LIB/'Poseidon_SSTO/entry_nominal_profile.ks'}

def extract(s,name):
    start=re.search(r'(?im)^function\s+'+name+r'\s*\{',s)
    if not start: raise ValueError(name)
    depth=1
    for t in re.finditer(r'//[^\n]*|"[^"\n]*"|[{}]',s[start.end():]):
        depth+=(t[0]=='{')-(t[0]=='}')
        if depth==0: return s[start.start():start.end()+t.end()]
    raise ValueError(name)

def alias(s,expr,var):
    i=s.index('{')+1
    parameters=re.match(r'(?is)\s*(?:(?:declare\s+)?parameter\b[^.]*\.\s*)+',s[i:])
    if parameters: i+=parameters.end()
    return s[:i]+f'\n  local {var} is {expr}.\n'+s[i:].replace(expr,var)

def candidates():
    specs={}
    def add(group,name,count,args,transform):
        original=extract(PATHS[group].read_text(encoding='utf-8'),name)
        specs[name]=dict(group=group,original=original,candidate=transform(original),count=count,args=args)
    add('math','changeRate',4000,4,lambda s: re.sub(r'SET start TO (MIN\([^\n]+?\)|MAX\([^\n]+?\))\.',r'RETURN \1.',s,flags=re.I).replace('    RETURN start.',''))
    add('aero','checksrt_inputs',2000,3,lambda s:alias(s,'dap["aerostr"]','aero_state'))
    add('aero','aerostr',2000,0,lambda s:alias(s,'dap["aerostr"]','aero_state'))
    def aoa_alias(s):
        s=s.replace('if not(css){','if not(css){\n        local output_state is dap["aoa"].')
        s=s.replace('}else{\n        set dap["css"]','}else{\n        local output_state is dap["css"].\n        set dap["css"]')
        return re.sub(r'(set )dap\["(?:aoa|css)"\](\[)',r'\1output_state\2',s)
    add('aero','aoa_bank_management',3000,4,aoa_alias)
    for name,key in [('envelope_apply_aoa_limits','aoa'),('envelope_apply_aerostr_limits','aerostr')]:
        add('control',name,4000,0,lambda s,key=key:alias(alias(s,f'dap["{key}"]','command_state'),'dap["envelope"]','envelope_state'))
    def binary(s):
        if '    for profile_index' not in s: return s
        i=s.index('    for profile_index')
        return s[:i]+'''    // Lower bound: retain the first matching upper sample at exact knots.
    local lower_index is 1.
    local upper_index is last_index.
    until lower_index >= upper_index {
        local middle_index is floor((lower_index+upper_index)/2).
        if energy_height_ <= entry_nominal_energy_samples[middle_index] {
            set upper_index to middle_index.
        } else {
            set lower_index to middle_index+1.
        }
    }
    local upper_energy is entry_nominal_energy_samples[lower_index].
    local lower_energy is entry_nominal_energy_samples[lower_index-1].
    local fraction is (energy_height_-lower_energy)/(upper_energy-lower_energy).
    local lower_range is entry_nominal_range_samples[lower_index-1].
    local upper_range is entry_nominal_range_samples[lower_index].
    return lower_range+(upper_range-lower_range)*fraction.
}'''
    add('nominal','entry_nominal_range_at_energy',2000,1,binary)
    control_source=PATHS['control'].read_text(encoding='utf-8')
    start=control_source.index('            aerostr().',control_source.index('dap:add("update"'))
    stop=control_source.index('envelope_apply_aerostr_limits().',start)+len('envelope_apply_aerostr_limits().')
    command_body='function dap_auto_aerostr_commands {\n'+control_source[start:stop]+'\n}'
    specs['dap_auto_aerostr_commands']=dict(group='control',original=command_body,candidate=command_body,count=1000,args=0,composed=True)
    branch_start=control_source.index('if dap["str_mode"] = "aoa"{',control_source.index('dap:add("update"'))
    open_brace=control_source.index('{',branch_start)
    depth=1
    for token in re.finditer(r'//[^\n]*|"[^"\n]*"|[{}]',control_source[open_brace+1:]):
        depth+=(token[0]=='{')-(token[0]=='}')
        if not depth:
            branch_body=control_source[open_brace+1:open_brace+1+token.start()]
            break
    command_body='function dap_auto_aoa_commands {\n'+branch_body.replace('ship:altitude','bench_altitude')+'\n}'
    specs['dap_auto_aoa_commands']=dict(group='control',original=command_body,candidate=command_body,count=1000,args=0,composed=True,rebound_read='ship:altitude -> bench_altitude')
    return specs

def generate(specs,production=False,names=None,log_name='pos_dap_bench_20261106.log'):
    out=['''// PASSIVE DAP command math: synthetic lexicons and pose getters only.
// Never invokes dap:setup/update, steering/throttle locks, engines, or protection scans.
if defined dap or defined main_step or defined AVES { print "DAP benchmark needs a fresh idle CPU.". until false { wait 1. } }
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/lib_math.ks").
RUNONCEPATH("0:/Libraries/lib_aerostr.ks").
// control.ks top level registers callbacks; this benchmark never invokes them.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/entry_nominal_profile.ks").
local bench_log is "0:/pos_dap_bench_20261106.log".
log "START|"+time:seconds to bench_log.
global AVES is lex("MaxRoll",45,"MaxYaw",10,"MaxPitch",30,"MinPitch",-15,
  "teamALTITUDE",10000,"Pitch_rate",lex("high",5,"low",2),"Rotation_rate",lex("high",10,"low",4)).
global bench_altitude is 20000.
global turn_roll is 0.
global bench_heading_values is list(90,95).
global bench_roll_values is list(0,0).
global bench_heading_index is 0.
global bench_roll_index is 0.
function compass_for_prograde {
  local result_value is bench_heading_values[mod(bench_heading_index,bench_heading_values:length)].
  set bench_heading_index to bench_heading_index+1.
  return result_value.
}
function roll_for {
  local result_value is bench_roll_values[mod(bench_roll_index,bench_roll_values:length)].
  set bench_roll_index to bench_roll_index+1.
  return result_value.
}
function pitch_for_prograde { return 4. }
function bench_prepare {
  parameter seed_value.
  set bench_heading_index to 0. set bench_roll_index to 0.
  set bench_heading_values to list(mod(seed_value*13,360),mod(seed_value*13+5,360)).
  set bench_roll_values to list(mod(seed_value*29,181)-90,mod(seed_value*31,181)-90).
  set bench_altitude to 5000. if mod(seed_value,2)=0 { set bench_altitude to 20000. }
  set dap to lex("aerostr",lex("distance_pitch",seed_value/7,"turn_pitch",mod(seed_value*17,121)-60,
      "turn_heading",mod(seed_value*11,720)-180,"turn_roll",mod(seed_value*19,181)-90,
      "aerostr_pitch",seed_value/3,"aerostr_heading",seed_value*5,"aerostr_Roll",seed_value/2,
      "targetPitch",seed_value*3-45,"targetDirection",0,"targetRoll",seed_value*7-90),
    "aoa",lex("target_aoa",seed_value*2-30,"target_bank",seed_value*7-90,
      "aoa_pitch",0,"aoa_yaw",0,"aoa_roll",0,"smooth_target_aoa",seed_value/5,
      "smooth_target_bank",seed_value/3,"base_pitch",mod(seed_value,3)*5),
    "css",lex("pitch_out",0,"yaw_out",0,"roll_out",0),
    "envelope",lex("max_aoa",30,"max_bank",45),"dt",0.02).
  if mod(seed_value,11)=0 { set dap["aoa"]["target_bank"] to 45. set dap["aerostr"]["targetRoll"] to -45. }
  if mod(seed_value,13)=0 { set dap["aoa"]["target_bank"] to -45. set dap["aerostr"]["targetRoll"] to 45. }
  if mod(seed_value,17)=0 { set dap["aoa"]["target_aoa"] to 30. set dap["aerostr"]["targetPitch"] to 30. }
  if mod(seed_value,19)=0 { set dap["aerostr"]["targetPitch"] to -15. }
}
function bench_capture {
  local a is dap["aerostr"]. local b is dap["aoa"]. local c is dap["css"].
  return list(a["aerostr_pitch"],a["aerostr_heading"],a["aerostr_Roll"],
    a["targetPitch"],a["targetDirection"],a["targetRoll"],b["target_aoa"],b["target_bank"],
    b["aoa_pitch"],b["aoa_yaw"],b["aoa_roll"],c["pitch_out"],c["yaw_out"],c["roll_out"],
    bench_heading_index,bench_roll_index,b["smooth_target_aoa"],b["smooth_target_bank"],b["base_pitch"]).
}
function bench_lists_equal {
  parameter before_value,after_value.
  for item_index in range(0,before_value:length) {
    if before_value[item_index] <> after_value[item_index] { return false. }
  }
  return true.
}
function bench_measure {
  parameter callback,bench_cases,bench_count,bench_name,bench_variant,bench_round,bench_log.
  bench_prepare(7).
  local ignored_value is 0.
  local start_clock is time:seconds.
  for bench_index in range(0,bench_count) { set ignored_value to callback(bench_cases[mod(bench_index,bench_cases:length)]). }
  local end_clock is time:seconds.
  log "TIME|"+bench_name+"|"+bench_variant+"|"+bench_round+"|"+bench_count+"|"+(end_clock-start_clock) to bench_log.
}''']
    craft=(LIB/'Poseidon_SSTO/craft_Poseidon_SSTO.ks').read_text(encoding='utf-8')
    out.append(extract(craft,'normalized_heading_error'))
    for name,spec in specs.items():
        for variant in ['original','candidate']:
            body=spec[variant]
            for dependency in ['checksrt_inputs','aerostr','envelope_apply_aerostr_limits','envelope_apply_aoa_limits','changeRate','aoa_bank_management']:
                body=re.sub(r'\b'+dependency+r'\(',f'bench_{variant}_{dependency}(',body)
            body=re.sub(r'(?i)(function\s+)'+name+r'\b',r'\1bench_'+variant+'_'+name,body,count=1)
            out.append(body)
        for variant in ['original','candidate','production']:
            callee=name if variant=='production' and not spec.get('composed') else f'bench_{variant}_{name}'
            if variant=='production' and spec.get('composed'):
                out.append(spec['original'].replace('function '+name,'function '+callee,1))
            params=','.join(f'bench_case[{i}]' for i in range(spec['args']))
            suffix='return 0.' if spec['args']==0 or name in ['checksrt_inputs','aoa_bank_management'] else ''
            prefix='' if suffix else 'return '
            out.append(f'function bench_run_{variant}_{name} {{ parameter bench_case. {prefix}{callee}({params}). {suffix} }}')
    out.append('''function bench_cases_for {
  parameter bench_name.
  local bench_cases is list().
  for sample_index in range(0,128) {
    local sample_a is mod(sample_index*29,361)-180.
    local sample_b is mod(sample_index*37,721)-360.
    if bench_name = "changeRate" { bench_cases:add(list(sample_a,sample_b,mod(sample_index,7)/10,mod(sample_index,11)-2)). }
    else if bench_name = "checksrt_inputs" { bench_cases:add(list(sample_a,sample_b,mod(sample_index*43,181)-90)). }
    else if bench_name = "aoa_bank_management" { bench_cases:add(list(sample_a,sample_b,mod(sample_index*7,91)-45,mod(sample_index,2)=0)). }
    else if bench_name = "entry_nominal_range_at_energy" { bench_cases:add(list(100000+sample_index*1500.25)). }
    else { bench_cases:add(list()). }
  }
  if bench_name = "changeRate" {
    for edge_case in list(list(10,10,0.1,2),list(0,20,0,3),list(0,20,-0.1,3),list(0,20,10,3),list(20,0,10,3)) { bench_cases:add(edge_case). }
  }
  if bench_name = "checksrt_inputs" {
    for edge_case in list(list(30,180,45),list(-15,-180,-45),list(0,540,0),list(0,-540,0)) { bench_cases:add(edge_case). }
  }
  if bench_name = "aoa_bank_management" {
    for edge_case in list(list(0,0,0,false),list(10,90,0,false),list(-10,-90,5,true),list(20,180,-5,false),list(20,360,0,true)) { bench_cases:add(edge_case). }
  }
  return bench_cases.
}''')
    for name,spec in specs.items():
        if names and name not in names: continue
        scalar=name in ['changeRate','entry_nominal_range_at_energy']
        out.extend(['{',f'print "Checking {name}".',f'local bench_cases is bench_cases_for("{name}").','local mismatch_count is 0.','local production_mismatch_count is 0.','local sample_index is 0.',
           'for bench_case in bench_cases {','bench_prepare(sample_index).',f'local expected_value is bench_run_original_{name}(bench_case).','local expected_state is bench_capture().',
           'bench_prepare(sample_index).',f'local candidate_value is bench_run_candidate_{name}(bench_case).',
           'if '+('expected_value <> candidate_value' if scalar else 'not bench_lists_equal(expected_state,bench_capture())')+' { set mismatch_count to mismatch_count+1. }',
           'bench_prepare(sample_index).',f'local production_value is bench_run_production_{name}(bench_case).',
           'if '+('expected_value <> production_value' if scalar else 'not bench_lists_equal(expected_state,bench_capture())')+' { set production_mismatch_count to production_mismatch_count+1. }',
           'set sample_index to sample_index+1.','}',f'log "CHECK|{name}|"+bench_cases:length+"|"+mismatch_count+"|"+production_mismatch_count to bench_log.',
           'for bench_round in list(1,2,3) {'])
        variant='production' if production else 'candidate'
        for when,v in [('bench_round = 2',variant),('true','original'),('bench_round <> 2',variant)]:
            out.append(f'if {when} {{ bench_measure(bench_run_{v}_{name}@,bench_cases,{spec["count"]},"{name}","{v}",bench_round,bench_log). }}')
        out.extend(['}','}'])
    if 'dap_auto_aoa_commands' in specs:
        # Compare a full sequence, not just isolated calls, for smoothing state.
        out.append('''{
local expected_trace is list().
bench_prepare(10).
for trace_index in range(0,200) {
    bench_trace_inputs(trace_index).
    bench_original_dap_auto_aoa_commands().
    expected_trace:add(bench_capture()).
}
local trace_errors is 0.
bench_prepare(10).
for trace_index in range(0,200) {
    bench_trace_inputs(trace_index).
    bench_candidate_dap_auto_aoa_commands().
    if not bench_lists_equal(expected_trace[trace_index],bench_capture()) { set trace_errors to trace_errors+1. }
}
local production_trace_errors is 0.
bench_prepare(10).
for trace_index in range(0,200) {
    bench_trace_inputs(trace_index).
    bench_production_dap_auto_aoa_commands().
    if not bench_lists_equal(expected_trace[trace_index],bench_capture()) { set production_trace_errors to production_trace_errors+1. }
}
log "TRACE|auto_aoa|200|"+trace_errors+"|"+production_trace_errors to bench_log.
}''')
        out.insert(1,'''function bench_trace_inputs {
parameter trace_index.
set dap["aoa"]["target_aoa"] to mod(trace_index*7,80)-10.
set dap["aoa"]["target_bank"] to mod(trace_index*13,181)-90.
set dap["aoa"]["base_pitch"] to 0. if mod(trace_index,3)=0 { set dap["aoa"]["base_pitch"] to 5. }
set dap["envelope"]["max_bank"] to 45. if mod(trace_index,5)=0 { set dap["envelope"]["max_bank"] to 20. }
set dap["dt"] to 0.02. if mod(trace_index,7)=0 { set dap["dt"] to 0.1. }
set bench_altitude to 5000. if mod(trace_index,2)=0 { set bench_altitude to 20000. }
}''')
    # Exact-knot and custom-table checks preserve the first duplicate interval.
    out.append('''{
local saved_energies is entry_nominal_energy_samples.
local saved_ranges is entry_nominal_range_samples.
local exact_errors is 0. local production_exact_errors is 0. local query_count is 0.
for energy_value in saved_energies {
  for offset_value in list(-0.00001,0,0.00001) {
    local query_energy is energy_value+offset_value.
    if bench_original_entry_nominal_range_at_energy(query_energy) <> bench_candidate_entry_nominal_range_at_energy(query_energy) { set exact_errors to exact_errors+1. }
    if bench_original_entry_nominal_range_at_energy(query_energy) <> entry_nominal_range_at_energy(query_energy) { set production_exact_errors to production_exact_errors+1. }
    set query_count to query_count+1.
  }
}
for energy_table in list(list(1),list(1,2),list(1,2,2,4),list(1,1,1),list(-10,-2,7,80)) {
  set entry_nominal_energy_samples to energy_table.
  set entry_nominal_range_samples to list().
  for energy_index in range(0,energy_table:length) { entry_nominal_range_samples:add(energy_index*17+3). }
  for query_energy in list(-11,-10,-2,0,1,1.00001,1.99999,2,2.00001,3,4,7,80,81) {
    if bench_original_entry_nominal_range_at_energy(query_energy) <> bench_candidate_entry_nominal_range_at_energy(query_energy) { set exact_errors to exact_errors+1. }
    if bench_original_entry_nominal_range_at_energy(query_energy) <> entry_nominal_range_at_energy(query_energy) { set production_exact_errors to production_exact_errors+1. }
    set query_count to query_count+1.
  }
}
set entry_nominal_energy_samples to saved_energies.
set entry_nominal_range_samples to saved_ranges.
log "KNOTS|"+query_count+"|"+exact_errors+"|"+production_exact_errors to bench_log.
}
log "DONE|"+time:seconds to bench_log.
print "DAP BENCHMARK DONE".''')
    if production:
        out.insert(1,'RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").')
    out[0]=out[0].replace('pos_dap_bench_20261106.log',log_name)
    (ROOT/'Script/POS_DAP_BENCH.ks').write_text('\n\n'.join(out)+'\n',encoding='utf-8')

if __name__=='__main__':
    snapshot=ROOT/('tools/'+sys.argv[sys.argv.index('--snapshot')+1] if '--snapshot' in sys.argv else 'tools/dap_candidates.json')
    if '--baseline' in sys.argv: specs=json.loads(snapshot.read_text(encoding='utf-8'))
    else:
        if snapshot.exists(): raise FileExistsError('Original snapshot already exists; use --baseline to preserve it.')
        specs=candidates()
        snapshot.write_text(json.dumps(specs,indent=2),encoding='utf-8')
    if '--inline' in sys.argv:
        specs['envelope_apply_aoa_limits']['candidate']='''function envelope_apply_aoa_limits {
    local command_state is dap["aoa"].
    local maximum_bank is dap["envelope"]["max_bank"].
    set command_state["target_aoa"] to min(command_state["target_aoa"],dap["envelope"]["max_aoa"]).
    set command_state["target_bank"] to max(-maximum_bank,min(command_state["target_bank"],maximum_bank)).
}'''
        specs['envelope_apply_aerostr_limits']['candidate']='''function envelope_apply_aerostr_limits {
    local command_state is dap["aerostr"].
    local maximum_bank is dap["envelope"]["max_bank"].
    set command_state["targetPitch"] to max(AVES["MinPitch"],min(command_state["targetPitch"],AVES["MaxPitch"])).
    set command_state["targetRoll"] to max(-maximum_bank,min(command_state["targetRoll"],maximum_bank)).
}'''
        (ROOT/'tools/dap_candidates_inline.json').write_text(json.dumps(specs,indent=2),encoding='utf-8')
    names=sys.argv[sys.argv.index('--names')+1].split(',') if '--names' in sys.argv else None
    log_name=sys.argv[sys.argv.index('--log')+1] if '--log' in sys.argv else 'pos_dap_bench_20261106.log'
    generate(specs,production='--production' in sys.argv,names=names,log_name=log_name)
