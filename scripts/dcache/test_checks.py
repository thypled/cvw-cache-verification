#!/usr/bin/env python
"""Adversarial parser tests: RC=0 must not turn incomplete/bad evidence into PASS."""
from __future__ import print_function
import unittest
from check import case, matrix, check_run, check_coverage, COVERS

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

    def test_urg_rc_zero_is_insufficient(self):
        self.assertTrue(check_coverage(DASHBOARD,ASSERTS,'OK',36,True)['passed'])
        for dash, asserts, log in [(DASHBOARD,ASSERTS,'Design Not Loaded Yet'),
                                   (DASHBOARD.replace('36','35'),ASSERTS,''),
                                   (DASHBOARD,ASSERTS.replace('Failure 0','Failure 1'),''),
                                   (DASHBOARD,ASSERTS.replace('cover_wb_service','other'),''),
                                   ('',ASSERTS,''), (DASHBOARD,'','')]:
            self.assertFalse(check_coverage(dash,asserts,log,36,True)['passed'])


if __name__ == '__main__':
    unittest.main()
