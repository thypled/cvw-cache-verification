#!/usr/bin/env python
"""Reproduce standalone CBO timing evidence with the existing VCS18 adapter."""
from __future__ import print_function
import argparse
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '../../../..'))
sys.path.insert(0, os.path.join(ROOT, 'scripts/dcache'))
import run

cli=argparse.ArgumentParser()
cli.add_argument('--out',required=True)
options=cli.parse_args()
args=argparse.Namespace(out=options.out,suite='cmo_timing_reference',seed=1,
                       delays=[0,0,0],fault=None,timeout=240,mutation=None)
r=None
try:
    r=run.Runner(args)
    r.gates()
    build=run.mkdir(r.path('build/timing'))
    work=run.mkdir(os.path.join(build,'work'))
    setup=os.path.join(build,'synopsys_sim.setup')
    run.write(setup,'WORK > DEFAULT\nDEFAULT : %s\nTIMEBASE = NS\nCS_ASSERT_STOP_NEXT_WAIT = TRUE\n'%work)
    r.env['SYNOPSYS_SIM_SETUP']=setup
    entries=[]
    for line in run.read(os.path.join(run.ROOT,'tb/dcache/acceptance/cmo_timing_20261005/files.f')).splitlines():
        entries.append('+incdir+'+os.path.join(run.ROOT,line[8:]) if line.startswith('+incdir+') else os.path.join(run.ROOT,line))
    filelist=os.path.join(build,'files.f')
    run.write(filelist,'\n'.join(entries)+'\n')
    r.command('timing/design_compile',[run.VCS+'/bin/vlogan','-full64','-sverilog','-timescale=1ns/1ps','-f',filelist],build)
    simv=os.path.join(build,'cmo_timing.simv')
    design_db=r.path('cov/design.vdb')
    r.command('timing/elab',[run.VCS+'/bin/vcs','-full64','-sverilog','-debug_acc+all',
              '-sim_res=1ps','-top','cmo_timing_tb','-o',simv,'-cm',run.CM,'-cm_dir',design_db],build)
    cwd=run.mkdir(r.path('runs/timing'))
    run_db=r.path('cov/run.vdb')
    rc,log=r.command('timing/sim',[simv,'+vcs+lic+wait','-cm',run.CM,'-cm_dir',run_db],cwd,240,required=False)
    content=run.read(log)
    rows=re.findall(r'^CMO_RESULT id=(\d+) name=(\S+) cycles=(\d+) fetch=(\d+) wb=(\d+) beats=(\d+) ack=(\d+) follower_bubble=(\d+)$',content,re.M)
    if rc or run.diagnostics(content) or len(rows)!=26 or 'CMO_TIMING_COMPLETE' not in content:
        raise RuntimeError('Timing scenario failed: '+log)
    for name in ('cmo_timing.vcd','cycles.csv'):
        if not os.path.isfile(os.path.join(cwd,name)):
            raise RuntimeError('Missing timing evidence: '+name)
    report=r.path('cov/report')
    r.command('timing/urg',[run.VCS+'/bin/urg','-full64','-dir',design_db,run_db,
              '-dbname',r.path('cov/merged.vdb'),'-report',report,'-format','both'],cwd)
    if r.source['manifest']!=run.manifest(run.ROOT):
        raise RuntimeError('Source changed during run')
    result=dict(passed=True,s4_acceptance=False,uvm_error_count=None,uvm_fatal_count=None,
                uvm_note='standalone RTL reference; UVM not instantiated',process_rc=rc,
                summary=re.findall(r'^DC_SUMMARY .*$',content,re.M),
                cases=[dict(zip(('id','name','sampled_posedges','fetch','wb','beats','ack','follower_bubble'),
                       [int(row[0]),row[1]]+[int(v) for v in row[2:]])) for row in rows],
                waveform=os.path.join(cwd,'cmo_timing.vcd'),cycles=os.path.join(cwd,'cycles.csv'),
                coverage=dict(design=design_db,run=run_db,report=report),
                source_sha256=r.source['manifest']['sha256'])
    run.save(r.path('results.json'),result)
    r.status.update(passed=True,cmo_cases=26,s4_acceptance=False)
    run.save(r.path('status.json'),r.status)
    print('CMO_TIMING_PASS '+json.dumps(result,sort_keys=True))
except Exception as e:
    if r:
        r.status.update(passed=False,error=str(e))
        run.save(r.path('status.json'),r.status)
    print('FAILED '+str(e))
    sys.exit(1)
