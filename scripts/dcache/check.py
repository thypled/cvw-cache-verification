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
SINGLE_TESTS = TESTS + ['dc_pipeline_sanity_test']
SANITY_COUNTS = (20,5,0,3,0,0,3,15,0)
KEYS = 'cpu_req stores flushes fetch wb beats ack cpu_compares wb_line_compares'.split()
PROFILES = [('baseline', (0,0,0)), ('first2', (2,0,0)), ('gap1', (0,1,0)),
            ('last2', (0,0,2)), ('combined212', (2,1,2))]
COVERS = ['cover_bus_request', 'cover_cpu_stall', 'cover_wb_service',
          'cover_ack_with_wb_beat', 'cover_bus_ack']


def case(test, seed=1, profile='baseline', delays=(0,0,0), fault=None):
    return dict(test=test, seed=seed, profile=profile, delays=list(delays), fault=fault,
                kind='negative' if fault else 'normal')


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
    return rows


def diagnostics(text):
    # UVM errors are checked separately; these are simulator/SVA failures.
    return re.findall(r'^.*(?:^Error[-:]|^Fatal:|^FATAL:|Assertion.*[Ff]ail|'
                      r'^.*\$fatal|Segmentation fault|Internal error).*$', text, re.M)


def check_run(text, rc, row):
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
    counts = SANITY_COUNTS if row['test'] == 'dc_pipeline_sanity_test' else COUNTS[TESTS.index(row['test'])]
    if row['test'] == 'dc_pipeline_sanity_test':
        pipeline = re.findall(r'^UVM_INFO[^\n]*\[DC_PIPE_SUMMARY\] ([^\n]+)', text, re.M)
        require(pipeline == ['requests=16 adjacent=8 setup=8 held_cycles=4'],
                'missing/wrong/duplicate pipeline scheduling summary')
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
    if full and (not all(matches.values()) or values.get('assert') != 100.0 or values.get('group', 0) < 89.88):
        failures.append('required full-matrix assertion/group/cover gate not met')
    return dict(passed=not failures, failures=failures, metrics=values, covers=matches, tests=normal_count)
