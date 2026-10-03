#!/usr/bin/env python
"""Re-evaluate existing EDA evidence with current gates; never claim a new run.

Requires byte-identical SV/filelist sources. Preserves the original verdict and
records a separate postprocessing verdict, including any scoped-coverage change.
"""
from __future__ import print_function
import argparse
import json
import os
import sys
import run
from check import check_run,check_coverage,check_s3_covers


def recheck(original,out,equivalence=None):
    original=os.path.abspath(original); out=os.path.abspath(out)
    if os.path.exists(out): raise RuntimeError('Refusing to replace a verdict: '+out)
    source=json.loads(run.read(os.path.join(original,'source.json')))
    original_status=json.loads(run.read(os.path.join(original,'status.json')))
    current=run.manifest(run.ROOT)
    def sv(m):
        return dict((r['path'],r['sha256']) for r in m['files']
                    if r['path'].endswith(('.sv','.svh','.vh','.f')))
    if sv(current)!=sv(source['manifest']):
        raise RuntimeError('SV/filelist differs from the compiled source; new EDA is required')
    old_rows=json.loads(run.read(os.path.join(original,'results.json')))
    rows=[]
    # Artifact logs are copied with their original directory layout. Guest
    # absolute paths are resolved through log/<kind>/<run-name>.log here.
    for old in old_rows:
        rel=old['log'].split('/log/',1)[1]
        log=os.path.join(original,'log',rel)
        result=dict(old)
        result.update(check_run(run.read(log),old['process_rc'],old))
        result['local_log']=log
        rows.append(result)
    if not rows or not all(r['passed'] for r in rows):
        raise RuntimeError('One or more run gates failed')
    commands=json.loads(run.read(os.path.join(original,'commands.json')))
    if not all(c['process_rc']==0 for c in commands):
        raise RuntimeError('Original EDA command failure')
    report=os.path.join(original,'cov/report_normal')
    suite=original_status['suite']
    normal=sum(r['kind']=='normal' for r in rows)
    coverage=check_coverage(run.read(os.path.join(report,'dashboard.txt')),
                            run.read(os.path.join(report,'asserts.txt')),
                            run.read(os.path.join(original,'log/urg.log')),normal,
                            suite in ('acceptance','full'))
    if suite=='s3':
        extra=check_s3_covers(run.read(os.path.join(report,'asserts.txt')))
        coverage['s3_covers']=extra
        coverage['passed'] &= extra['passed']
        coverage['failures'] += extra['failures']
    if not coverage['passed']: raise RuntimeError('Coverage obligations not met')
    eq=None
    if suite=='acceptance':
        eq_path=equivalence or os.path.join(original,'equivalence.json')
        eq=json.loads(run.read(eq_path))
        if not eq.get('passed'): raise RuntimeError('SV01 equivalence failed/missing')
        eq_root=os.path.dirname(os.path.abspath(eq_path))
        eq_source=json.loads(run.read(os.path.join(eq_root,'source.json')))
        if sv(eq_source['manifest'])!=sv(current):
            raise RuntimeError('Equivalence source differs from current SV/filelist')
        eq_commands=json.loads(run.read(os.path.join(eq_root,'commands.json')))
        if not eq_commands or not all(c['process_rc']==0 for c in eq_commands):
            raise RuntimeError('Equivalence EDA command failure')
        sv_trace=run.read(os.path.join(eq_root,'equivalence/sv.trace'))
        uvm_trace=run.read(os.path.join(eq_root,'equivalence/uvm.trace'))
        if sv_trace!=uvm_trace or len(sv_trace.splitlines())!=6:
            raise RuntimeError('Actual SV01 trace comparison failed')
    result=dict(passed=True,validation_mode='current Python gates over existing EDA logs; no new simulation',
                original_output=original,original_status=original_status,
                compiled_sv_filelist_identical=True,compiled_source_sha256=source['manifest']['sha256'],
                current_manifest_sha256=current['sha256'],suite=suite,normal=normal,
                negative=sum(r['kind']=='negative' for r in rows),results=rows,
                coverage=coverage,equivalence=eq)
    run.mkdir(out)
    run.save(os.path.join(out,'recheck.json'),result)
    print('RECHECK_PASS '+out)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--original',required=True); p.add_argument('--out',required=True)
    p.add_argument('--equivalence',help='separately executed SV01 equivalence.json')
    a=p.parse_args()
    try: recheck(a.original,a.out,a.equivalence)
    except (RuntimeError,OSError,ValueError) as e:
        print('RECHECK_FAIL: '+str(e)); return 1
    return 0

if __name__=='__main__': sys.exit(main())
