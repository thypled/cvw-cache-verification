#!/usr/bin/env python
"""Fail-closed checks for the fixed S1B matrix (Python 2.7 / 3, stdlib only)."""
from __future__ import print_function
import re

TESTS = ['dc_test', 'dc_s1b_test', 'dc_s1b02_test', 'dc_s1b03_test',
         'dc_s1b04a_test', 'dc_s1b04b_test', 'dc_s1b04c_test', 'dc_s1b05_test']
COUNTS = [(2,0,0,1,0,0,1,2,0), (5,0,0,3,0,0,3,5,0),
          (25,12,0,1,0,0,1,13,0), (11,2,0,2,0,0,2,9,0),
          (11,0,0,6,0,0,6,11,0), (8,1,0,5,1,8,6,7,1),
          (11,2,0,6,1,8,7,9,1), (15,3,2,6,3,24,9,10,3)]
SINGLE_TESTS = TESTS + ['dc_pipeline_sanity_test','dc_s3_h1_test','dc_s3_h2_test']
SANITY_COUNTS = (20,5,0,3,0,0,3,15,0)
S3_CASES = ['H1_%s_w%d' % (relation,w) for relation in ('EQ','NEQ') for w in range(4)] + [
    'H2_CONTROL','H2_SAME','H2_DIFF_1','H2_DIFF_3','H2_SWAP','PLRU_DISTINGUISH']
S3_COUNTS = {'h1':(14,1,0,10,1,8,11,13,1),
             'h2':(32,8,0,12,4,32,16,24,4),
             'plru':(15,4,0,6,2,16,8,11,2)}
MUTATIONS = {'h1':('dc_s3_h1_test','H1_EQ_w0','S3_H1_DIRTY_FORWARD'),
             'h2':('dc_s3_h2_test','H2_DIFF_3','S3_H2_LRU_WRITE')}
KEYS = 'cpu_req stores flushes fetch wb beats ack cpu_compares wb_line_compares'.split()
PROFILES = [('baseline', (0,0,0)), ('first2', (2,0,0)), ('gap1', (0,1,0)),
            ('last2', (0,0,2)), ('combined212', (2,1,2))]
COVERS = ['cover_bus_request', 'cover_cpu_stall', 'cover_wb_service',
          'cover_ack_with_wb_beat', 'cover_bus_ack']
LEGACY_ASSERTS = ['dc_top.sva.'+c for c in (
    'assert_cache_bus_rw_no_x','assert_cache_bus_rw_onehot0','assert_bus_request_stable_until_ack',
    'assert_cpu_fields_held_while_stalled','assert_bus_eventually_ack','assert_wb_beat_known',
    'assert_ack_with_beat_only_on_last','assert_ack_is_one_cycle','assert_bus_address_known_and_aligned')] + [
    'dc_top.dut.CacheWays[%d].dirty_sva.writable.assert_dirty_same_set_forward'%w for w in range(4)]


def case(test, seed=1, profile='baseline', delays=(0,0,0), fault=None, case_id=None, mutation=None):
    row=dict(test=test, seed=seed, profile=profile, delays=list(delays), fault=fault,
             kind='rtl_negative' if mutation else 'negative' if fault else 'normal')
    if case_id: row['case_id']=case_id
    if mutation: row['mutation']=mutation
    return row


def matrix(suite):
    rows = []
    if suite in ('smoke', 'full', 'acceptance'):
        seeds = (1,) if suite == 'smoke' else (1,2,3)
        rows = [case(t, s) for t in TESTS for s in seeds]
    if suite in ('full', 'acceptance'):
        rows += [case(t, 1, p, d) for t in (TESTS[3], TESTS[5], TESTS[6])
                 for p, d in PROFILES[1:]]
    if suite in ('negative', 'acceptance'):
        rows += [case(TESTS[0], fault='expected_byte'),
                 case(TESTS[5], fault='drop_wb_beat')]
    if suite == 's3':
        rows=[case('dc_s3_h1_test' if c.startswith('H1') else 'dc_s3_h2_test',case_id=c)
              for c in S3_CASES]
        rows += [case('dc_s3_h1_test',profile='combined212',delays=(2,1,2),case_id='H1_EQ_w0'),
                 case('dc_s3_h2_test',profile='combined212',delays=(2,1,2),case_id='H2_DIFF_3'),
                 case('dc_pipeline_sanity_test')]
    return rows


def diagnostics(text):
    # UVM errors are checked separately; these are simulator/SVA failures.
    return re.findall(r'^.*(?:^Error[-:]|^Fatal:|^FATAL:|Assertion.*[Ff]ail|'
                      r'^.*\$fatal|Segmentation fault|Internal error).*$', text, re.M)


def check_run(text, rc, row):
    if row.get('mutation'):
        return check_mutation(text,rc,row)
    failures = []
    def require(ok, reason):
        if not ok:
            failures.append(reason)
    severity = {}
    for key in ('UVM_ERROR', 'UVM_FATAL'):
        found = re.findall(r'^' + key + r'\s*:\s*(\d+)\s*$', text, re.M)
        severity[key] = int(found[0]) if len(found) == 1 else None
        require(len(found) == 1, 'missing/duplicate ' + key + ' summary')
    require(rc == 0, 'process rc=' + str(rc))
    require('VCSSimulationReport' in re.sub(r'\s+', '', text) and '$finish called' in text,
            'missing normal simulator completion')
    require('O-2018.09-SP2' in text, 'missing VCS18 runtime version')
    require('Running test ' + row['test'] + '...' in text, 'wrong/missing test name')
    delays = tuple(row['delays'])
    require('Memory extra waits: first=%d gap=%d last=%d' % delays in text,
            'effective delays differ from requested configuration')
    sim_errors = diagnostics(text)
    require(not sim_errors, 'simulator/assertion failure')
    require(severity['UVM_FATAL'] == 0, 'UVM_FATAL is not zero')
    summaries = re.findall(r'^UVM_INFO[^\n]*\[DC_SUMMARY\] (cpu_req=[^\n]+)', text, re.M)
    require(len(summaries) == 1, 'missing/duplicate DC_SUMMARY')
    summary = dict((k, int(v)) for k, v in re.findall(r'(\w+)=(\d+)', summaries[0])) if len(summaries) == 1 else {}
    if row['test'].startswith('dc_s3_'):
        cid=row.get('case_id','')
        require(cid in S3_CASES,'unknown/missing S3 case')
        ids=re.findall(r'^UVM_INFO[^\n]*\[DC_S3_CASE\] (\S+)[^\n]*$',text,re.M)
        require(ids == [cid],'wrong/missing/duplicate S3 case evidence')
        family='h1' if cid.startswith('H1') else 'plru' if cid=='PLRU_DISTINGUISH' else 'h2'
        counts=S3_COUNTS[family]
        if family=='h1':
            way=int(cid[-1])
            triggers=re.findall(r'^DC_H1_TRIGGER .*$',text,re.M)
            require(any('CacheWays[%d]'%way in t and ('write_set=1 read_set=%d'%(1 if '_EQ_' in cid else 2)) in t
                        for t in triggers),'missing target H1 clean-to-dirty trigger')
        if family=='h2':
            holds=0 if cid=='H2_CONTROL' else 1 if cid=='H2_DIFF_1' else 3
            hold_rows=re.findall(r'^DC_H2_HOLD .*$',text,re.M)
            require(len(hold_rows)==holds,'wrong H2 hold count')
            require(holds==0 or 'DC_H2_RELEASE ' in text,'missing H2 release edge')
            s,t=(2,1) if cid=='H2_SWAP' else (1,1) if cid=='H2_SAME' else (1,2)
            require(all(('Mset=%d Eset=%d'%(s,t)) in h for h in hold_rows),'wrong H2 E/M relation')
            require(holds==0 or re.search(r'DC_H2_RELEASE .*set=%d hit=1000 old=110 curr=010 next=010'%s,text),
                    'missing correct H2 release history')
    else:
        counts = SANITY_COUNTS if row['test'] == 'dc_pipeline_sanity_test' else COUNTS[TESTS.index(row['test'])]
    if row['test'] == 'dc_pipeline_sanity_test':
        pipeline = re.findall(r'^UVM_INFO[^\n]*\[DC_PIPE_SUMMARY\] ([^\n]+)', text, re.M)
        require(pipeline == ['requests=16 adjacent=8 setup=8 held_cycles=4'],
                'missing/wrong/duplicate pipeline scheduling summary')
    elif row['test'].startswith('dc_s3_') and row.get('case_id')!='PLRU_DISTINGUISH':
        cid=row.get('case_id','')
        pipe='requests=2 adjacent=0 setup=2 held_cycles=0' if cid.startswith('H1') else \
             'requests=2 adjacent=1 setup=1 held_cycles=%d'%(0 if cid=='H2_CONTROL' else 1 if cid=='H2_DIFF_1' else 3)
        require(re.findall(r'^UVM_INFO[^\n]*\[DC_PIPE_SUMMARY\] ([^\n]+)',text,re.M)==[pipe],
                'wrong/missing S3 scheduling summary')
    expected = dict(zip(KEYS, counts))
    expected['cpu_done'] = expected['cpu_req']
    expected.update(dict((k, 0) for k in ('cpu_pending','bus_plan','flush_plan','bus_pending')))
    if row['fault'] == 'drop_wb_beat':
        expected['beats'] -= 1
    for key, value in sorted(expected.items()):
        require(summary.get(key) == value, '%s: observed=%s expected=%s' % (key, summary.get(key), value))
    errors = re.findall(r'^UVM_ERROR\s+[^\n]*\[([^\]]+)\] ([^\n]+)', text, re.M)
    injected = re.findall(r'^UVM_INFO[^\n]*\[DC_INJECT\] ([^\n]+)', text, re.M)
    fault = row['fault']
    if not fault:
        require(severity['UVM_ERROR'] == 0 and not errors, 'normal run has UVM_ERROR')
        require(not injected, 'normal run injected a fault')
    else:
        # Require the intended detection, not a particular number of cascaded
        # diagnostics. Keep a narrow allowlist so unrelated errors still fail.
        if fault == 'expected_byte':
            primary = [r'Load mismatch at 0*48: got 2222000000000001 expected 2222000000000000']
            patterns = primary
        else:
            primary = [r'BUS_BEAT order mismatch: (?:' + '|'.join(
                'got beat=%d expected %d' % (beat, beat-1) for beat in range(4,8)) + ')',
                r'WRITEBACK ACK after 7 beats, expected 8']
            patterns = primary + [r'WRITEBACK line mismatch at ACK: bus=5 addr=0*180',
                                  r'Expected 8 writeback beats, got 7']
        def matches(pattern, message):
            return re.match('(?:' + pattern + ')$', message) is not None
        require(bool(errors) and severity['UVM_ERROR'] == len(errors),
                'missing checker errors or inconsistent UVM error summary')
        for tag, message in errors:
            require(tag == 'DC_SCB' and any(matches(p, message) for p in patterns),
                    'unexpected negative diagnostic: ' + tag + ' ' + message)
        require(any(tag == 'DC_SCB' and any(matches(p, msg) for p in primary)
                    for tag, msg in errors), 'missing primary checker for ' + fault)
        injection = (r'Corrupting one expected byte: op=1 addr=0*48' if fault == 'expected_byte' else
                     r'Dropping one SCB WB beat: op=8 bus=5 beat=3')
        require(len(injected) == 1 and re.search(injection, injected[0]) is not None,
                'missing/wrong/duplicate injection')
        # The checker must fire after the injection, not just anywhere in the file.
        require(bool(injected) and bool(errors) and text.find('[DC_INJECT]') < text.find('UVM_ERROR '),
                'checker did not follow injection')
    return dict(passed=not failures, failures=failures, process_rc=rc,
                uvm_error=severity['UVM_ERROR'], uvm_fatal=severity['UVM_FATAL'],
                assertion_failures=len(sim_errors), summary=summary,
                injected_fault=fault, observed_checker=[m for _, m in errors])


def check_mutation(text,rc,row):
    failures=[]
    mutation=row['mutation']; test,cid,checker=MUTATIONS[mutation]
    def require(ok,why):
        if not ok: failures.append(why)
    require(rc not in (124,137,143),'mutation run timed out/terminated')
    require('O-2018.09-SP2' in text,'missing VCS18 runtime version')
    require('Running test '+test+'...' in text,'wrong mutation test')
    require('[DC_S3_CASE] '+cid in text,'wrong/missing mutation case')
    detected=re.findall(r'^.*'+checker+r':[^\n]*$',text,re.M)
    require(len(detected)==1,'missing/duplicate primary '+checker)
    trigger='DC_H1_TRIGGER' if mutation=='h1' else 'DC_H2_RELEASE'
    require(trigger in text and checker in text and text.index(trigger)<text.index(checker),
            'primary assertion did not follow intended trigger')
    if mutation=='h1':
        require(re.search(r'DC_H1_TRIGGER .*CacheWays\[0\].*write_set=1 read_set=1 old_dirty=0 new_dirty=1',text),
                'wrong H1 mutation set/way/clean-to-dirty trigger')
    else:
        require(re.search(r'DC_H2_RELEASE .*set=1 hit=1000 old=110 curr=100 next=000',text),
                'wrong H2 mutation distinguishing history')
        require(re.search(r'S3_H2_LRU_WRITE: set=1 ',text),'wrong H2 detected set')
    errors=diagnostics(text)
    prop='assert_dirty_same_set_forward' if mutation=='h1' else 'assert_hit_history_write'
    # VCS18 prints the assertion context on its Fatal line and the action ID
    # on the following line. Require both; do not treat a generic fatal as PASS.
    require(re.search(re.escape(prop)+r': started at \d+ps failed at \d+ps',text),
            'missing actual assertion failure context')
    require(bool(errors) and all(checker in e or (e.startswith('Fatal:') and prop in e) for e in errors),
            'unexpected/missing simulator failure')
    require(not re.search(r'^UVM_(?:ERROR|FATAL)\s+[^\n]*\[',text,re.M),'unrelated UVM diagnostic')
    require('Cannot connect' not in text and 'license checkout failed' not in text.lower(),'license failure')
    return dict(passed=not failures,failures=failures,process_rc=rc,uvm_error=None,uvm_fatal=None,
                assertion_failures=len(detected),summary={},injected_fault=mutation,
                observed_checker=detected,expected_assertion_failure=True)


def check_coverage(dashboard, asserts, urg_log, normal_count, full):
    failures = []
    match = re.search(r'Number of tests:\s*(\d+)', dashboard)
    if not match or int(match.group(1)) != normal_count:
        failures.append('wrong/missing merged test count')
    if re.search(r'Error|Fatal|Design Not Loaded Yet', urg_log, re.I):
        failures.append('URG error diagnostic (even if process rc=0)')
    metrics = re.search(r'SCORE\s+LINE\s+COND\s+TOGGLE\s+FSM\s+BRANCH\s+ASSERT\s+GROUP\s*\n([\d.\s]+)', dashboard)
    values = dict(zip('score line cond toggle fsm branch assert group'.split(),
                      [float(v) for v in metrics.group(1).split()])) if metrics else {}
    if len(values) != 8:
        failures.append('missing coverage metrics')
    failure_count = re.search(r'^Failure\s+(\d+)\s', asserts, re.M)
    if not failure_count or int(failure_count.group(1)) != 0:
        failures.append('missing/nonzero assertion failure report')
    matches = {}
    for name in COVERS:
        found = re.search(r'^dc_top\.sva\.' + name + r'\s+\d+\s+\d+\s+\d+\s+(\d+)\s+\d+\s*$', asserts, re.M)
        matches[name] = int(found.group(1)) if found else 0
    legacy={}
    for name in LEGACY_ASSERTS:
        found=re.search(r'^'+re.escape(name)+r'\s+\d+\s+\d+\s+\d+\s+(\d+)\s+(\d+)\s+\d+\s*$',asserts,re.M)
        legacy[name]=bool(found and int(found.group(1))>0 and int(found.group(2))==0)
    # New per-set history properties add unexercised S5 sets to URG's global
    # ASSERT denominator. Preserve the original assertion obligation explicitly
    # instead of comparing that expanded percentage to the old 100% baseline.
    if full and (not all(matches.values()) or not all(legacy.values()) or values.get('group', 0) < 89.88):
        failures.append('required full-matrix assertion/group/cover gate not met')
    return dict(passed=not failures, failures=failures, metrics=values, covers=matches,
                legacy_asserts=legacy,tests=normal_count)


def check_s3_covers(asserts):
    required=[]
    for way in range(4):
        root='dc_top.dut.CacheWays[%d].dirty_sva.writable.'%way
        required += [root+c for c in ('cover_h1_clean_to_dirty_same_set',
                     'cover_h1_dirty_to_clean_same_set','cover_h1_different_set_update')]
    required += ['dc_top.dut.vict.cacheLRU.lru_sva.sets[%d].four_way.cover_hit_history_write'%s for s in (1,2)]
    counts={}
    for name in required:
        match=re.search(r'^'+re.escape(name)+r'\s+\d+\s+\d+\s+\d+\s+(\d+)\s+\d+\s*$',asserts,re.M)
        counts[name]=int(match.group(1)) if match else 0
    return dict(passed=all(counts.values()),covers=counts,
                failures=['missing S3 cover '+k for k,v in counts.items() if not v])
