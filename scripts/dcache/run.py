#!/usr/bin/env python
"""Standalone VCS18 D-cache runner. No non-stdlib dependencies; Python 2.7/3."""
from __future__ import print_function
import argparse
import difflib
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import time
from check import SINGLE_TESTS, S3_CASES, MUTATIONS, case, matrix, check_run, check_coverage, check_s3_covers, diagnostics

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '../..'))
VCS = '/home/vcs/synopsys_apps/vcs18_verdi18/vcs/O-2018.09-SP2'
SCL = '/home/vcs/synopsys_apps/scl/2021.03'
CM = 'line+cond+fsm+tgl+branch+assert'


def read(path):
    with io.open(path, encoding='utf-8', errors='replace') as f:
        return f.read()


def write(path, value):
    with io.open(path, 'w', encoding='utf-8') as f:
        f.write(value if isinstance(value, type(u'')) else value.decode('utf-8'))


def save(path, value):
    write(path, json.dumps(value, indent=2, sort_keys=True, ensure_ascii=True) + '\n')


def mkdir(path):
    if not os.path.isdir(path):
        os.makedirs(path)
    return path


def manifest(root):
    paths = ['tb/tb_cache.sv']
    for folder in ('src', 'tb/dcache', 'scripts/dcache'):
        for base, dirs, files in os.walk(os.path.join(root, folder)):
            dirs[:] = sorted(d for d in dirs if d not in ('__pycache__', 'out'))
            paths.extend(os.path.relpath(os.path.join(base, n), root) for n in sorted(files)
                         if n.endswith(('.sv', '.svh', '.vh', '.f', '.py')))
    rows = []
    for path in sorted(set(paths)):
        with open(os.path.join(root, path), 'rb') as f:
            data = f.read()
        rows.append(dict(path=path, sha256=hashlib.sha256(data).hexdigest(),
                         lines=len(data.splitlines())))
    canonical = ''.join('%s  %s\n' % (r['sha256'], r['path']) for r in rows)
    return dict(sha256=hashlib.sha256(canonical.encode('utf-8')).hexdigest(), files=rows)


def active_sources(root):
    """Resolve package includes and reject files silently omitted from files.f."""
    lines = read(os.path.join(root, 'tb/dcache/files.f')).splitlines()
    incdirs = [os.path.join(root, line[len('+incdir+'):]) for line in lines
               if line.startswith('+incdir+')]
    seen = set()
    def visit(path):
        path = os.path.normpath(path)
        if path in seen:
            return
        seen.add(path)
        for name in re.findall(r'`include\s+"([^"]+)"', read(path)):
            if name == 'uvm_macros.svh':
                continue
            candidates = [os.path.join(os.path.dirname(path), name)] + [os.path.join(d, name) for d in incdirs]
            existing = [p for p in candidates if os.path.isfile(p)]
            if not existing:
                raise RuntimeError('Unresolved TB include: ' + name)
            visit(existing[0])
    for line in lines:
        if line.startswith('tb/'):
            visit(os.path.join(root, line.strip()))
    expected = set(os.path.join(base, name)
                   for folder in ('infrastructure', 'sequences', 'tests')
                   for base, _, files in os.walk(os.path.join(root, 'tb/dcache', folder))
                   for name in files
                   if name.endswith('.sv'))
    if seen != expected:
        raise RuntimeError('files.f/include closure differs from normal UVM inventory')
    return set(os.path.relpath(p, root) for p in seen)


def git_info():
    if not os.path.exists(os.path.join(ROOT, '.git')):
        path = os.path.join(ROOT, '.dc-source.json')
        if not os.path.isfile(path):
            raise RuntimeError('Missing .dc-source.json: export with --prepare from the source repository')
        return json.loads(read(path))
    def git(args):
        return subprocess.check_output(['git'] + args, cwd=ROOT).decode('utf-8').strip()
    return dict(commit=git(['rev-parse', 'HEAD']),
                dirty_status=git(['status', '--porcelain', '--untracked-files=all', '--',
                                  'src', 'tb/dcache', 'tb/tb_cache.sv', 'scripts/dcache']),
                manifest=manifest(ROOT))


def prepare(dest, mutation=None):
    dest = os.path.abspath(dest)
    if os.path.exists(dest):
        raise RuntimeError('Snapshot destination already exists: ' + dest)
    info = git_info()
    os.makedirs(dest)
    for row in info['manifest']['files']:
        target = os.path.join(dest, row['path'])
        mkdir(os.path.dirname(target))
        shutil.copy2(os.path.join(ROOT, row['path']), target)
    save(os.path.join(dest, '.dc-source.json'), info)
    if manifest(dest) != info['manifest']:
        raise RuntimeError('Source changed while exporting')
    if mutation:
        relative='src/cache/cacheway.sv' if mutation=='h1' else 'src/cache/cache.sv'
        path=os.path.join(dest,relative)
        original=read(path)
        old,new=(('if (CacheSetData == CacheSetTag) Dirty <= SetDirtyWay;',
                  "if (CacheSetData == CacheSetTag) Dirty <= SetDirtyWay ? DirtyBits[CacheSetTag] : 1'b0;") if mutation=='h1' else
                 ('((SelAdrTag | SelHPTW | Stall)', '((SelAdrTag | SelHPTW)'))
        if original.count(old)!=1:
            raise RuntimeError('Mutation target is not unique: '+relative)
        changed=original.replace(old,new)
        write(path,changed)
        patch=''.join(difflib.unified_diff(original.splitlines(True),changed.splitlines(True),
                      fromfile='normal/'+relative,tofile=mutation+'/'+relative))
        write(os.path.join(dest,'mutation.diff'),patch)
        info.update(mutation=mutation,base_manifest_sha256=info['manifest']['sha256'],
                    mutation_patch_sha256=hashlib.sha256(patch.encode('utf-8')).hexdigest())
        info['manifest']=manifest(dest)
        save(os.path.join(dest,'.dc-source.json'),info)
    print('SNAPSHOT ' + dest + ' sha256=' + info['manifest']['sha256'])


class Runner(object):
    def __init__(self, args):
        self.args = args
        self.out = os.path.abspath(args.out)
        if os.path.exists(self.out):
            raise RuntimeError('Refusing to reuse existing output directory: ' + self.out)
        for path in (ROOT, self.out):
            if any(ord(c) > 127 or c.isspace() for c in path):
                raise RuntimeError('EDA requires ASCII paths without spaces; use --prepare')
        mkdir(self.out)
        self.env = os.environ.copy()
        self.env.update(VCS_HOME=VCS, SCL_HOME=SCL, VCS_USE_MALLOC='1',
                        VCS_TARGET_ARCH='linux64', LC_ALL='C',
                        LM_LICENSE_FILE='27000@localhost.localdomain',
                        SNPSLMD_LICENSE_FILE='27000@localhost.localdomain')
        self.env.pop('VCS_ARCH_OVERRIDE', None)
        self.env['PATH'] = VCS + '/bin:' + SCL + '/linux64/bin:/home/vcs/bin:' + self.env.get('PATH', '')
        self.commands = []
        self.results = []
        self.source = git_info()
        if self.source['manifest'] != manifest(ROOT):
            raise RuntimeError('Exported source differs from .dc-source.json manifest')
        if self.source.get('mutation') != self.args.mutation:
            raise RuntimeError('Requested mutation differs from exported source provenance')
        save(self.path('source.json'), self.source)
        active_paths = active_sources(ROOT)
        active = [r for r in self.source['manifest']['files'] if r['path'] in active_paths]
        write(self.path('active_sources.tsv'), 'path\tphysical_lines\tsha256\n' + ''.join(
              '%s\t%d\t%s\n' % (r['path'], r['lines'], r['sha256']) for r in active))
        save(self.path('config.json'), vars(args))
        self.status = dict(passed=False, suite=args.suite, source_sha256=self.source['manifest']['sha256'],
                           source_commit=self.source['commit'], started_utc=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
        save(self.path('status.json'), self.status)

    def path(self, name):
        result = os.path.join(self.out, name)
        mkdir(os.path.dirname(result))
        return result

    def command(self, name, argv, cwd, timeout=600, required=True):
        log = self.path('log/' + name + '.log')
        print('START ' + name)
        sys.stdout.flush()
        start = time.time()
        with open(log, 'wb') as f:
            rc = subprocess.call(['timeout', '--kill-after=10s', str(timeout) + 's'] + argv,
                                 cwd=cwd, env=self.env, stdout=f, stderr=subprocess.STDOUT)
        entry = dict(name=name, argv=argv, cwd=cwd, process_rc=rc, log=log,
                     seconds=round(time.time()-start, 3))
        self.commands.append(entry)
        save(self.path('commands.json'), self.commands)
        print('END %s rc=%d' % (name, rc))
        if required and (rc or diagnostics(read(log))):
            raise RuntimeError('Command failed: ' + name + '; see ' + log)
        return rc, log

    def gates(self):
        for tool in ('vlogan', 'vcs'):
            _, log = self.command(tool + '_id', [VCS + '/bin/' + tool, '-ID'], self.out)
            if not re.search(r'\bVCS O-2018\.09-SP2(?:_Full64)?\b', read(log)):
                raise RuntimeError('Version gate failed: ' + log)

    def build(self, name, legacy=False, trace=False):
        build = mkdir(self.path('build/' + name))
        work = mkdir(os.path.join(build, 'work'))
        setup = os.path.join(build, 'synopsys_sim.setup')
        write(setup, 'WORK > DEFAULT\nDEFAULT : %s\nTIMEBASE = NS\nCS_ASSERT_STOP_NEXT_WAIT = TRUE\n' % work)
        self.env['SYNOPSYS_SIM_SETUP'] = setup
        lines = []
        for line in read(os.path.join(ROOT, 'tb/dcache/files.f')).splitlines():
            line = line.strip()
            if not line or line.startswith('//'):
                continue
            if legacy and line.startswith('tb/'):
                continue
            if line.startswith('+incdir+'):
                line = '+incdir+' + os.path.join(ROOT, line[len('+incdir+'):])
            else:
                line = os.path.join(ROOT, line)
            lines.append(line)
        if legacy:
            lines.append(os.path.join(ROOT, 'tb/tb_cache.sv'))
        if trace:
            lines.append(os.path.join(ROOT, 'tb/dcache/acceptance/dc_sv01_trace.sv'))
        filelist = os.path.join(build, 'files.f')
        write(filelist, '\n'.join(lines) + '\n')
        compile_args = [VCS + '/bin/vlogan', '-full64', '-sverilog', '-timescale=1ns/1ps']
        if not legacy:
            compile_args += ['-ntb_opts', 'uvm-1.2']
            self.command(name + '/uvm_compile', compile_args, build)
        self.command(name + '/design_compile', compile_args + ['-f', filelist], build)
        top = 'tb_cache' if legacy else 'dc_top'
        simv = os.path.join(build, top + '.simv')
        elab = [VCS + '/bin/vcs', '-full64', '-sverilog', '-debug_acc+all', '-sim_res=1ps',
                '-top', top, '-o', simv]
        if not legacy:
            elab += ['-CFLAGS', '-DVCS', VCS + '/etc/uvm-1.2/dpi/uvm_dpi.cc']
        if not trace:
            elab += ['-cm', CM, '-cm_dir', self.path('cov/elab.vdb')]
        self.command(name + '/elab', elab, build)
        return simv

    def run_one(self, simv, row):
        stem = '%s_%s%s_seed%d' % (row['test'],
               (row.get('case_id')+'_') if row.get('case_id') else '',
               row.get('mutation') or row['fault'] or row['profile'], row['seed'])
        category = row['kind']
        cwd = mkdir(self.path('runs/' + category + '/' + stem))
        cov = self.path('cov/' + category + '/' + stem + '.vdb')
        argv = [simv, '+UVM_TESTNAME=' + row['test'], '+ntb_random_seed=' + str(row['seed']),
                '+vcs+lic+wait', '-cm', CM, '-cm_dir', cov]
        argv += ['+%s=%d' % (k, v) for k, v in zip(
                 ('DC_FIRST_DELAY', 'DC_BEAT_GAP', 'DC_LAST_DELAY'), row['delays'])]
        if row['fault']:
            argv.append('+DC_CHECKER_FAULT=' + row['fault'])
        if row.get('case_id'):
            argv += ['+DC_S3_CASE='+row['case_id'],'+DC_HISTORY_TRACE']
        if self.args.wave and (row.get('mutation') or
            (row.get('case_id') in ('H1_EQ_w0','H2_DIFF_3','PLRU_DISTINGUISH') and row['profile'] in ('baseline','custom'))):
            argv.append('+DC_WAVE')
        rc, log = self.command(category + '/' + stem, argv, cwd, self.args.timeout, required=False)
        result = dict(row)
        result.update(check_run(read(log), rc, row))
        result.update(log=log, coverage=cov, source_commit=self.source['commit'],
                      source_sha256=self.source['manifest']['sha256'])
        wave=os.path.join(cwd,'dc_history.vcd')
        if '+DC_WAVE' in argv:
            result['waveform']=wave
            if not os.path.isfile(wave):
                result['passed']=False
                result['failures'].append('missing requested VCD')
        if not os.path.isdir(cov):
            result['passed'] = False
            result['failures'].append('missing coverage database')
        self.results.append(result)
        save(self.path('results.json'), self.results)
        keys = ['kind','test','profile','seed','delays','injected_fault','process_rc','uvm_error',
                'uvm_fatal','assertion_failures','passed','summary','observed_checker',
                'source_commit','source_sha256','log','coverage','failures']
        write(self.path('regression.tsv'), '\t'.join(keys) + '\n' + ''.join(
              '\t'.join(json.dumps(r.get(k), sort_keys=True) for k in keys) + '\n' for r in self.results))
        print(('PASS ' if result['passed'] else 'FAIL ') + stem + ' ' + '; '.join(result['failures']))

    def coverage(self):
        normal = [r for r in self.results if r['kind'] == 'normal']
        if not normal:
            return None
        report = self.path('cov/report_normal')
        argv = [VCS + '/bin/urg', '-full64', '-dir', self.path('cov/elab.vdb')]
        argv += [r['coverage'] for r in normal]
        argv += ['-dbname', self.path('cov/merged_normal'), '-report', report, '-format', 'both']
        rc, log = self.command('urg', argv, self.out, required=False)
        paths = [os.path.join(report, p) for p in ('dashboard.txt', 'asserts.txt')]
        if rc or not all(os.path.isfile(p) for p in paths):
            raise RuntimeError('URG failed or report missing')
        result = check_coverage(read(paths[0]), read(paths[1]), read(log), len(normal),
                                self.args.suite in ('acceptance', 'full'))
        if self.args.suite=='s3':
            extra=check_s3_covers(read(paths[1]))
            result['s3_covers']=extra
            result['passed'] &= extra['passed']
            result['failures'] += extra['failures']
        result.update(report=report, database=self.path('cov/merged_normal.vdb'), process_rc=rc)
        save(self.path('coverage.json'), result)
        return result

    def equivalence(self):
        logs = []
        for legacy in (True, False):
            name = 'equiv_sv' if legacy else 'equiv_uvm'
            simv = self.build(name, legacy=legacy, trace=True)
            argv = [simv, '+ntb_random_seed=1', '+vcs+lic+wait']
            if not legacy:
                argv += ['+UVM_TESTNAME=dc_test', '+DC_FIRST_DELAY=0', '+DC_BEAT_GAP=0', '+DC_LAST_DELAY=0']
            rc, log = self.command(name + '/run', argv, os.path.dirname(simv), self.args.timeout)
            content = read(log)
            if legacy:
                if 'PASS: SV01 clean load miss, refill, and same-line hit' not in content or 'VCSSimulationReport' not in re.sub(r'\s+', '', content):
                    raise RuntimeError('Legacy SV01 did not complete')
            elif not check_run(content, rc, case('dc_test'))['passed']:
                raise RuntimeError('UVM SV01 gate failed')
            logs.append(content)
        traces = [re.findall(r'^DC_TRACE (.*)$', log, re.M) for log in logs]
        for name, trace in zip(('sv', 'uvm'), traces):
            write(self.path('equivalence/' + name + '.trace'), '\n'.join(trace) + '\n')
        expected_line = ''.join('%016x' % ((i+1)*0x1111000000000000 + i) for i in reversed(range(8)))
        valid = traces[0] == traces[1] and len(traces[0]) == 6
        for trace in traces:
            valid = valid and sum('CPU_REQ addr=00000000000048' in t for t in trace) == 2
            valid = valid and sum('CPU_DONE addr=00000000000048 data=2222000000000001' in t for t in trace) == 2
            valid = valid and sum('FETCH addr=00000000000040' in t for t in trace) == 1
            valid = valid and sum(('ACK addr=00000000000040 beat=7 line=' + expected_line) in t for t in trace) == 1
        result = dict(passed=bool(valid), records=len(traces[0]),
                      scope='SV01 only, two explicit loads at 0x48, fixed delays (0,0,0), cycle relative to first request',
                      sv_trace=self.path('equivalence/sv.trace'), uvm_trace=self.path('equivalence/uvm.trace'))
        save(self.path('equivalence.json'), result)
        if not valid:
            raise RuntimeError('SV01 traces differ or expected transaction/data checks failed')
        return result

    def execute(self):
        self.gates()
        if self.args.suite == 'single':
            rows = [case(self.args.test, self.args.seed, 'custom', self.args.delays, self.args.fault,
                         self.args.case_id)]
        elif self.args.suite == 's3-mutation':
            test,cid,_=MUTATIONS[self.args.mutation]
            rows=[case(test,case_id=cid,mutation=self.args.mutation)]
        else:
            rows = matrix(self.args.suite)
        save(self.path('matrix.json'), rows)
        if rows:
            simv = self.build('uvm')
            for row in rows:
                self.run_one(simv, row)
            if not all(r['passed'] for r in self.results):
                raise RuntimeError('Regression failed; inspect results.json')
            self.status['coverage'] = self.coverage()
            if self.status['coverage'] and not self.status['coverage']['passed']:
                raise RuntimeError('Coverage gate failed')
        if self.args.suite in ('acceptance', 'equivalence'):
            self.status['equivalence'] = self.equivalence()
        if manifest(ROOT) != self.source['manifest']:
            raise RuntimeError('Source changed during run')
        self.status.update(passed=True, normal=sum(r['kind']=='normal' for r in self.results),
                           negative=sum(r['kind']=='negative' for r in self.results),
                           rtl_negative=sum(r['kind']=='rtl_negative' for r in self.results),
                           finished_utc=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
        save(self.path('status.json'), self.status)
        print('ACCEPTANCE_PASS ' + self.out)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prepare', metavar='NEW_DIR', help='export sources and provenance; no EDA tools run')
    parser.add_argument('--suite', choices=['smoke','full','negative','single','equivalence','acceptance','s3','s3-mutation'], default='smoke')
    parser.add_argument('--out', help='new output directory, must not exist')
    parser.add_argument('--test', choices=SINGLE_TESTS, default='dc_test')
    parser.add_argument('--seed', type=int, default=1)
    parser.add_argument('--delays', type=int, nargs=3, default=[0,0,0], metavar=('FIRST','GAP','LAST'))
    parser.add_argument('--fault', choices=['expected_byte','drop_wb_beat'])
    parser.add_argument('--case',dest='case_id',choices=S3_CASES)
    parser.add_argument('--mutation',choices=sorted(MUTATIONS))
    parser.add_argument('--wave',action='store_true',help='VCD for representative S3 windows and RTL negatives')
    parser.add_argument('--timeout', type=int, default=240, help='wall seconds per simulation')
    args = parser.parse_args()
    if args.prepare:
        prepare(args.prepare,args.mutation)
        return 0
    if not args.out:
        parser.error('--out is required')
    if min(args.delays) < 0 or args.seed < 1 or args.timeout < 1:
        parser.error('delays must be nonnegative; seed/timeout must be positive')
    if args.suite != 'single' and (args.fault or args.test != 'dc_test' or args.seed != 1 or args.delays != [0,0,0]):
        parser.error('--test/--seed/--delays/--fault overrides require --suite single')
    if args.fault and args.test != ('dc_test' if args.fault == 'expected_byte' else 'dc_s1b04b_test'):
        parser.error('fault must use its designated test')
    if args.mutation and args.suite!='s3-mutation' or args.suite=='s3-mutation' and not args.mutation:
        parser.error('--mutation is required exclusively for s3-mutation')
    if args.suite=='single' and args.test.startswith('dc_s3_'):
        if not args.case_id or args.test != ('dc_s3_h1_test' if args.case_id.startswith('H1') else 'dc_s3_h2_test'):
            parser.error('S3 single requires a matching --case')
    elif args.case_id:
        parser.error('--case requires an S3 single test')
    runner = None
    try:
        runner = Runner(args)
        runner.execute()
        return 0
    except (RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        print('ACCEPTANCE_FAIL: ' + str(exc), file=sys.stderr)
        if runner:
            runner.status['failure'] = str(exc)
            save(runner.path('status.json'), runner.status)
        return 1


if __name__ == '__main__':
    sys.exit(main())
