#!/usr/bin/env python3
"""Render actual VCD transitions; never construct an expected waveform."""
from pathlib import Path
import argparse,bisect,csv,hashlib,json,re
from PIL import Image,ImageDraw,ImageFont

root=Path(__file__).resolve().parents[4]
parser=argparse.ArgumentParser()
parser.add_argument('--evidence',type=Path,default=root/'out/cmo_timing_20261005_001/evidence')
parser.add_argument('--out',type=Path,default=Path(__file__).resolve().parent/'images')
a=parser.parse_args(); a.out.mkdir(parents=True,exist_ok=True)
vcd=a.evidence/'runs/timing/cmo_timing.vcd'
scopes=[];names={};widths={};histories={};now=0;values=False
for raw in vcd.open():
 s=raw.strip(); p=s.split()
 if not values:
  if s.startswith('$scope'):scopes.append(p[2])
  elif s.startswith('$upscope'):scopes.pop()
  elif s.startswith('$var'):
   names['.'.join(scopes+[p[4]])]=p[3]; widths[p[3]]=int(p[2])
  elif s.startswith('$enddefinitions'):values=True
  continue
 if s.startswith('#'):now=int(s[1:]);continue
 if not s or s[0]=='$':continue
 if s[0] in 'bB':
  value,code=s[1:].split();value=value.lower()
  value=value.rjust(widths.get(code,len(value)),value[0] if value[0] in 'xz' else '0')
 elif s[0] in '01xXzZ':value,code=s[0].lower(),s[1:]
 else:continue
 h=histories.setdefault(code,[])
 if h and h[-1][0]==now:h[-1]=(now,value)
 elif not h or h[-1][1]!=value:h.append((now,value))

def hist(path):return histories[names['cmo_timing_tb.'+path]]
def at(path,t):
 h=hist(path);i=bisect.bisect_right([x[0] for x in h],t)-1
 return h[i][1] if i>=0 else 'x'
def fmt(v,kind):
 if 'x' in v or 'z' in v:return v
 n=int(v,2)
 if kind=='hex':return '0x%X'%n
 if kind=='state':return {0:'ACCESS',1:'FETCH',2:'WRITEBACK',3:'WRITE_LINE',4:'ADDR_SETUP',5:'FLUSH',6:'FLUSH_WB'}.get(n,str(n))
 if kind=='rw':return {0:'idle',1:'WB',2:'FETCH'}.get(n,v)
 if kind=='int':return str(n)
 return v
log=(a.evidence/'log/timing/sim.log').read_text()
starts={int(i):(name,int(t)) for i,name,t in re.findall(r'CMO_BEGIN id=(\d+) name=(\S+) t=(\d+)',log)}
ready={int(i):int(t) for i,t in re.findall(r'CMO_READY id=(\d+) t=(\d+)',log)}
rows=list(csv.DictReader((a.evidence/'runs/timing/cycles.csv').open()))
assert all(None not in x for x in rows),'malformed CSV'
# Verify CSV PRE against VCD at t-1 (input #1step), POST against VCD at t+1.
checks={'state':('dut.cachefsm.CurrState',10),'cache_stall':('vif.CacheStall',2),
 'stall':('vif.Stall',2),'committed':('vif.CacheCommitted',2),'cmo':('vif.CMOpM',16),
 'ack':('vif.CacheBusAck',2),'tag_set':('dut.CacheSetTag',10),'data_set':('dut.CacheSetData',10)}
for row in rows:
 t=int(row['time_ps'])-(1 if row['sample']=='PRE' else 0)
 for col,(path,base) in checks.items():
  v=at(path,t)
  assert 'x' not in v and int(v,2)==int(row[col],base),(row,col,v)

spec=[('clk','clk','bit'),('CMOpM','vif.CMOpM','bin'),('PAdr (M)','vif.PAdr','hex'),
 ('NextSet (E)','vif.NextSet','hex'),('FSM','dut.cachefsm.CurrState','state'),
 ('CacheStall','vif.CacheStall','bit'),('external Stall','vif.Stall','bit'),
 ('CacheCommitted','vif.CacheCommitted','bit'),('CacheBusRW','vif.CacheBusRW','rw'),
 ('CacheBusAdr','vif.CacheBusAdr','hex'),('ACK','vif.CacheBusAck','bit'),
 ('service valid','vif.tb_bus_beat_valid','bit'),('service index','vif.tb_bus_beat_index','int'),
 ('ClearValid','dut.ClearValid','bit'),('ClearDirty','dut.ClearDirty','bit'),
 ('SetValid','dut.SetValid','bit'),('SetDirty','dut.SetDirty','bit'),
 ('selected write ways','write_en','bin'),('target valid bits','target_valid','bin'),
 ('target dirty bits','target_dirty','bin'),('tag read set','dut.CacheSetTag','int'),
 ('data read set','dut.CacheSetData','int')]
font=ImageFont.truetype('/System/Library/Fonts/Menlo.ttc',17)
small=ImageFont.truetype('/System/Library/Fonts/Menlo.ttc',14)
title=ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf',25)
allmeta=[]
for cid in [3,6,9,11,14,15,17,20]:
 name,start=starts[cid]; completion=ready[cid];begin=start-10;end=completion+15
 W=1800;top=135;rowh=34;left=260;right=1760;H=top+len(spec)*rowh+100
 im=Image.new('RGB',(W,H),'white');d=ImageDraw.Draw(im)
 x=lambda t:left+(t-begin)*(right-left)/(end-begin)
 d.text((22,20),name,font=title,fill='#183844')
 d.text((22,58),'Actual VCS O-2018.09-SP2 VCD | time resolution 1 ps | clock period 10 ps',font=small,fill='#4b5960')
 d.text((22,82),'PRE ready at t=%d ps; withdraw CMO / launch follower at t=%d ps'%(completion,completion+5),font=small,fill='#4b5960')
 for t in range(begin,end+1,10):
  d.line((x(t),top-10,x(t),top+len(spec)*rowh),fill='#e1e8ec')
  d.text((x(t)-14,H-66),str(t-start),font=small,fill='#607480')
 for i,(label,path,kind) in enumerate(spec):
  cy=top+i*rowh+14;hi=cy-9;lo=cy+9
  d.text((18,cy-10),label,font=font,fill='#213747')
  d.line((left,cy+16,right,cy+16),fill='#edf1f3')
  points=[(begin,at(path,begin))]+[(t,v) for t,v in hist(path) if begin<t<end]+[(end,at(path,end))]
  prev=None
  for j,(t,v) in enumerate(points[:-1]):
   xa=x(t);xb=x(points[j+1][0]);color='#156078'
   if kind=='bit':
    yy=hi if v=='1' else lo
    if prev is not None:d.line((xa,prev,xa,yy),fill=color,width=2)
    d.line((xa,yy,xb,yy),fill=color,width=2);prev=yy
   else:
    span=xb-xa;k=min(4,span/3)
    d.line([(xa,cy),(xa+k,hi),(xb-k,hi),(xb,cy),(xb-k,lo),(xa+k,lo),(xa,cy)],fill=color,width=2)
    text=fmt(v,kind)
    if d.textlength(text,font=small)<span-7:d.text(((xa+xb-d.textlength(text,font=small))/2,cy-8),text,font=small,fill=color)
 for t,label,color in [(start+5,'P0 action','#6f7e8a'),(completion,'P_READY (PRE)','#8f4d15')]:
  d.line((x(t),top-16,x(t),top+len(spec)*rowh),fill=color,width=2)
  d.text((x(t)+5,top-35),label,font=small,fill=color)
 fword=fmt(at('vif.ReadDataWord',completion+9),'hex')
 d.text((left,H-38),'Time relative to CMO launch (ps). Follower LOAD PRE data: '+fword,font=small,fill='#213747')
 outfile=a.out/('%02d_%s.png'%(cid,name.lower()));im.save(outfile)
 meta={'case_id':cid,'case_name':name,'vcd_sha256':hashlib.sha256(vcd.read_bytes()).hexdigest(),
       'window_ps':[begin,end],'cmo_launch_ps':start,'ready_pre_ps':completion,
       'follower_launch_ps':completion+5,'follower_load_pre_ps':completion+10,'follower_load_data':fword,
       'signals':[{'label':label,'path':'cmo_timing_tb.'+path,'changes':[(begin,at(path,begin))]+[(t,v) for t,v in hist(path) if begin<t<=end]} for label,path,kind in spec]}
 (outfile.with_suffix('.json')).write_text(json.dumps(meta,indent=2)+'\n');allmeta.append(meta)
print(json.dumps({'rendered':len(allmeta),'csv_rows_verified_against_vcd':len(rows),'images':[x['case_name'] for x in allmeta]},indent=2))
