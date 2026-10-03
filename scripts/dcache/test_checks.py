#!/usr/bin/env python
"""Adversarial parser tests: RC=0 must not turn incomplete/bad evidence into PASS."""
from __future__ import print_function
import unittest
from check import case, matrix, check_run, check_coverage, check_s3_covers, COVERS, S3_COUNTS, KEYS, LEGACY_ASSERTS

NORMAL = '''Compiler version O-2018.09-SP2_Full64
UVM_INFO @ 0: reporter [RNTST] Running test dc_test...
UVM_INFO test(1) @ 0: env [DC_TEST] Memory extra waits: first=0 gap=0 last=0
UVM_INFO scb(1) @ 0: env [DC_SUMMARY] cpu_req=2 cpu_done=2 stores=0 flushes=0 fetch=1 wb=0 beats=0 ack=1 cpu_compares=2 wb_line_compares=0 cpu_pending=0 bus_plan=0 flush_plan=0 bus_pending=0
UVM_ERROR : 0
UVM_FATAL : 0
$finish called from file uvm_root.svh
V C S   S i m u l a t i o n   R e p o r t
'''
DASHBOARD = '''Number of tests: 36
SCORE LINE COND TOGGLE FSM BRANCH ASSERT GROUP
82.16 78.40 88.99 82.90 61.11 73.84 100.00 89.88
'''
ASSERTS = 'Failure 0 0.00\n' + ''.join('dc_top.sva.%s 0 0 100 1 0\n' % c for c in COVERS)
ASSERTS += ''.join('%s 0 0 100 1 0 0\n'%a for a in LEGACY_ASSERTS)
WB_NORMAL = NORMAL.replace('dc_test...', 'dc_s1b04b_test...').replace(
    'cpu_req=2 cpu_done=2 stores=0 flushes=0 fetch=1 wb=0 beats=0 ack=1 cpu_compares=2 wb_line_compares=0',
    'cpu_req=8 cpu_done=8 stores=1 flushes=0 fetch=5 wb=1 beats=7 ack=6 cpu_compares=7 wb_line_compares=1')
WB_INJECT = 'UVM_INFO scb(1) [DC_INJECT] Dropping one SCB WB beat: op=8 bus=5 beat=3\n'
WB_ERRORS = ['BUS_BEAT order mismatch: got beat=%d expected %d' % (b,b-1) for b in range(4,8)] + [
    'WRITEBACK ACK after 7 beats, expected 8',
    'WRITEBACK line mismatch at ACK: bus=5 addr=00000000000180',
    'Expected 8 writeback beats, got 7']


def wb_negative(messages):
    return WB_INJECT + ''.join('UVM_ERROR scb(2) [DC_SCB] ' + m + '\n' for m in messages) + \
        WB_NORMAL.replace('UVM_ERROR : 0', 'UVM_ERROR : %d' % len(messages))


class Checks(unittest.TestCase):
    def test_matrix_is_exact(self):
        rows = matrix('acceptance')
        self.assertEqual((len(rows), sum(r['kind']=='normal' for r in rows)), (38,36))
        self.assertEqual(len(set((r['test'],r['seed'],tuple(r['delays']),r['fault']) for r in rows)),38)
        self.assertEqual(len(matrix('smoke')),8)
        self.assertEqual(len(matrix('negative')),2)

    def test_normal_and_false_passes(self):
        self.assertTrue(check_run(NORMAL,0,case('dc_test'))['passed'])
        for bad in [NORMAL.replace('cpu_done=2','cpu_done=1'),
                    NORMAL.replace('cpu_pending=0','cpu_pending=1'),
                    NORMAL.replace('cpu_compares=2','cpu_compares=0'),
                    NORMAL.replace('UVM_ERROR : 0','UVM_ERROR : 1'),
                    NORMAL.replace('UVM_FATAL : 0',''),
                    NORMAL.replace('$finish called','truncated'),
                    NORMAL + 'Fatal: assertion failed\n',
                    NORMAL + 'UVM_ERROR scb(2) [DC_MEMORY] mismatch\n',
                    NORMAL.replace('first=0','first=2'),
                    NORMAL + 'UVM_ERROR : 0\n',
                    NORMAL.replace('dc_test...', 'dc_s1b_test...')]:
            self.assertFalse(check_run(bad,0,case('dc_test'))['passed'], bad)
        self.assertFalse(check_run(NORMAL,124,case('dc_test'))['passed'])

    def test_pipeline_sanity_requires_scheduling_evidence(self):
        text = NORMAL.replace('dc_test...', 'dc_pipeline_sanity_test...').replace(
            'cpu_req=2 cpu_done=2 stores=0 flushes=0 fetch=1 wb=0 beats=0 ack=1 cpu_compares=2',
            'cpu_req=20 cpu_done=20 stores=5 flushes=0 fetch=3 wb=0 beats=0 ack=3 cpu_compares=15')
        row = case('dc_pipeline_sanity_test')
        scheduling = 'UVM_INFO driver(1) [DC_PIPE_SUMMARY] requests=16 adjacent=8 setup=8 held_cycles=4\n'
        self.assertTrue(check_run(text + scheduling, 0, row)['passed'])
        for bad in [text, text + scheduling.replace('adjacent=8', 'adjacent=0'),
                    text + scheduling * 2, (text + scheduling).replace('cpu_done=20', 'cpu_done=19')]:
            self.assertFalse(check_run(bad, 0, row)['passed'])

    def test_negative_requires_exact_injection_and_checker(self):
        injection = 'UVM_INFO scb(1) [DC_INJECT] Corrupting one expected byte: op=1 addr=00000000000048\n'
        error = 'UVM_ERROR scb(2) [DC_SCB] Load mismatch at 00000000000048: got 2222000000000001 expected 2222000000000000\n'
        negative = injection + error + NORMAL.replace('UVM_ERROR : 0','UVM_ERROR : 1')
        row = case('dc_test', fault='expected_byte')
        self.assertTrue(check_run(negative,0,row)['passed'])
        for bad in [NORMAL, negative.replace(injection,''), negative.replace('[DC_SCB]','[DC_MEMORY]'),
                    negative.replace('op=1','op=2'), negative.replace('00000000000048','00000000000040'),
                    error + injection + NORMAL.replace('UVM_ERROR : 0','UVM_ERROR : 1')]:
            self.assertFalse(check_run(bad,0,row)['passed'])

    def test_drop_beat_accepts_primary_without_cascade(self):
        row = case('dc_s1b04b_test', fault='drop_wb_beat')
        for messages in [WB_ERRORS, WB_ERRORS[:1], WB_ERRORS[4:5], WB_ERRORS[:2]]:
            self.assertTrue(check_run(wb_negative(messages),0,row)['passed'], messages)

    def test_drop_beat_rejects_false_detections(self):
        row = case('dc_s1b04b_test', fault='drop_wb_beat')
        valid = wb_negative(WB_ERRORS[:1])
        for bad in [wb_negative([]), wb_negative(WB_ERRORS[5:]),
                    wb_negative(['BUS_BEAT order mismatch: got beat=7 expected 3']),
                    wb_negative(WB_ERRORS[:1] + ['Unexpected BUS_FETCH']),
                    valid.replace('[DC_SCB]', '[DC_MEMORY]'),
                    valid.replace('UVM_ERROR : 1', 'UVM_ERROR : 7'),
                    valid.replace(WB_INJECT, ''), valid.replace('op=8 bus=5 beat=3', 'op=8 bus=6 beat=3'),
                    valid.replace(WB_INJECT, '') + WB_INJECT]:
            self.assertFalse(check_run(bad,0,row)['passed'], bad)
        self.assertFalse(check_run(valid,124,row)['passed'])

    def test_urg_rc_zero_is_insufficient(self):
        self.assertTrue(check_coverage(DASHBOARD,ASSERTS,'OK',36,True)['passed'])
        for dash, asserts, log in [(DASHBOARD,ASSERTS,'Design Not Loaded Yet'),
                                   (DASHBOARD.replace('36','35'),ASSERTS,''),
                                   (DASHBOARD,ASSERTS.replace('Failure 0','Failure 1'),''),
                                   (DASHBOARD,ASSERTS.replace('cover_wb_service','other'),''),
                                   ('',ASSERTS,''), (DASHBOARD,'','')]:
            self.assertFalse(check_coverage(dash,asserts,log,36,True)['passed'])

    def test_s3_matrix_preserves_baseline_and_case_identity(self):
        rows=matrix('s3')
        self.assertEqual(len(rows),17)
        self.assertEqual(len(set((r['test'],r.get('case_id'),tuple(r['delays'])) for r in rows)),17)
        self.assertEqual(len(matrix('acceptance')),38)

    def test_s3_requires_actual_hold_and_correct_history(self):
        counts=dict(zip(KEYS,S3_COUNTS['h2']))
        counts.update(cpu_done=32,cpu_pending=0,bus_plan=0,flush_plan=0,bus_pending=0)
        summary='cpu_req=32 '+ ' '.join('%s=%d'%x for x in sorted(counts.items()) if x[0]!='cpu_req')
        text=rewrite_summary(NORMAL.replace('dc_test...','dc_s3_h2_test...'),summary)
        text += 'UVM_INFO seq(1) [DC_S3_CASE] H2_DIFF_3\n'
        text += 'UVM_INFO drv(1) [DC_PIPE_SUMMARY] requests=2 adjacent=1 setup=1 held_cycles=3\n'
        text += 'DC_H2_HOLD t=100 Mset=1 Eset=2 curr=110 stored=110 hit=1000\n'*3
        text += 'DC_H2_RELEASE t=140 set=1 hit=1000 old=110 curr=010 next=010\n'
        row=case('dc_s3_h2_test',case_id='H2_DIFF_3')
        self.assertTrue(check_run(text,0,row)['passed'])
        for bad in [text.replace('next=010','next=000'),text.replace('Eset=2','Eset=1'),
                    text.replace('held_cycles=3','held_cycles=0'),text.replace('cpu_done=32','cpu_done=31')]:
            self.assertFalse(check_run(bad,0,row)['passed'])

    def test_rtl_negative_requires_specific_trigger_and_primary(self):
        text='''Compiler version O-2018.09-SP2_Full64
UVM_INFO reporter [RNTST] Running test dc_s3_h2_test...
UVM_INFO seq(1) [DC_S3_CASE] H2_DIFF_3
DC_H2_RELEASE t=140 set=1 hit=1000 old=110 curr=100 next=000
assert_hit_history_write: started at 140ps failed at 150ps
Fatal: dc_lru_sva.sv assert_hit_history_write: at time 150 ps
S3_H2_LRU_WRITE: set=1 stored history differs from independent hit update
'''
        row=case('dc_s3_h2_test',case_id='H2_DIFF_3',mutation='h2')
        self.assertTrue(check_run(text,1,row)['passed'])
        for bad in [text.replace('set=1 stored','set=2 stored'),text.replace('old=110','old=100'),
                    text.replace('S3_H2_LRU_WRITE','S3_H2_LRU_HOLD'),
                    text+'UVM_ERROR test(1) [DC_DRAIN] timeout\n',text+'Segmentation fault\n']:
            self.assertFalse(check_run(bad,1,row)['passed'])
        self.assertFalse(check_run(text,124,row)['passed'])

    def test_s3_cover_gate_rejects_empty_antecedents(self):
        self.assertFalse(check_s3_covers(ASSERTS)['passed'])

    def test_expanded_assert_denominator_preserves_legacy_obligations(self):
        dash=DASHBOARD.replace('100.00','46.90')
        self.assertTrue(check_coverage(dash,ASSERTS,'OK',36,True)['passed'])
        self.assertFalse(check_coverage(dash,ASSERTS.replace(LEGACY_ASSERTS[0],'missing'),'OK',36,True)['passed'])

    def test_recheck_cannot_reuse_different_sv_or_empty_evidence(self):
        import json,os,shutil,tempfile
        import run
        from recheck import recheck
        folder=tempfile.mkdtemp(prefix='dc_recheck_')
        try:
            manifest=run.manifest(run.ROOT)
            bad=json.loads(json.dumps(manifest))
            next(r for r in bad['files'] if r['path'].endswith('.sv'))['sha256']='0'*64
            for name,value in [('source.json',{'manifest':bad}),('status.json',{'suite':'s3'})]:
                with open(os.path.join(folder,name),'w') as f: json.dump(value,f)
            with self.assertRaises(RuntimeError): recheck(folder,os.path.join(folder,'new'))
            with open(os.path.join(folder,'source.json'),'w') as f: json.dump({'manifest':manifest},f)
            with open(os.path.join(folder,'results.json'),'w') as f: json.dump([],f)
            with self.assertRaises(RuntimeError): recheck(folder,os.path.join(folder,'new'))
            self.assertFalse(os.path.exists(os.path.join(folder,'new')))
        finally: shutil.rmtree(folder)


def rewrite_summary(text,summary):
    import re
    return re.sub(r'\[DC_SUMMARY\] [^\n]+','[DC_SUMMARY] '+summary,text)


if __name__ == '__main__':
    unittest.main()
