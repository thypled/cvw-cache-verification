#!/usr/bin/env python3
"""Build the S3 PDF from verified metadata and real-VCD figure files."""
import argparse,json
from pathlib import Path
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.enums import TA_LEFT
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import SimpleDocTemplate,Paragraph,Spacer,Image,Table,TableStyle,PageBreak

def build(evidence,out):
    data=json.loads((evidence/'summary.json').read_text())
    if not data.get('passed'): raise ValueError('Refusing to publish an unverified acceptance report')
    pdfmetrics.registerFont(TTFont('CN','/System/Library/Fonts/STHeiti Light.ttc',subfontIndex=0))
    pdfmetrics.registerFont(TTFont('CNB','/System/Library/Fonts/STHeiti Medium.ttc',subfontIndex=0))
    ink=colors.HexColor('#183549'); teal=colors.HexColor('#146B73')
    body=ParagraphStyle('body',fontName='CN',fontSize=10.5,leading=17,textColor=ink,
                        spaceAfter=8,wordWrap='CJK')
    small=ParagraphStyle('small',parent=body,fontSize=8.5,leading=13)
    heading=ParagraphStyle('heading',parent=body,fontName='CNB',fontSize=21,leading=29,spaceAfter=12)
    sub=ParagraphStyle('sub',parent=body,fontName='CNB',fontSize=13,leading=20,spaceBefore=8,spaceAfter=8)
    mono=ParagraphStyle('mono',fontName='Courier',fontSize=8.5,leading=13,textColor=ink,spaceAfter=8)
    story=[]
    def p(text,style=body): story.append(Paragraph(text,style))
    def page(title,eyebrow):
        if story:story.append(PageBreak())
        p(eyebrow,small);p(title,heading)
    def table(rows,widths):
        cells=[[Paragraph(str(c),small) for c in row] for row in rows]
        t=Table(cells,colWidths=widths,repeatRows=1,hAlign='LEFT')
        t.setStyle(TableStyle([('BACKGROUND',(0,0),(-1,0),colors.HexColor('#EAF2F4')),
            ('VALIGN',(0,0),(-1,-1),'TOP'),('LINEBELOW',(0,0),(-1,0),0.7,teal),
            ('LINEBELOW',(0,1),(-1,-1),0.25,colors.HexColor('#DDE5E9')),
            ('TOPPADDING',(0,0),(-1,-1),5),('BOTTOMPADDING',(0,0),(-1,-1),5)]))
        story.append(t);story.append(Spacer(1,10))
    def figure(stem):
        im=Image(str(evidence/'images'/f'{stem}.png'))
        im.drawHeight=im.imageHeight*519/im.imageWidth;im.drawWidth=519
        story.append(im);story.append(Spacer(1,10))

    page('S3 / H1 与 H2 动态验收报告','CVW D-cache verification  |  2026-10-03  |  VCS O-2018.09-SP2')
    p('结论：S3 在既定单元验证范围内完成。H1 dirty forwarding 与 H2 PLRU 历史更新的局部 SVA、定向刺激、隔离突变和实际波形证据已闭合。生产 RTL 未修改。',sub)
    table([['验证组成','结果','证据'],['S3 定向配置','16 / 16 通过','四路 H1 同/异组；H2 对照、1/3 拍保持、交换组；PLRU 区分；延迟变体'],
        ['流水调度 sanity','1 / 1 通过','E/M 预读、完成采样、STORE-LOAD bubble、有限保持与归属'],
        ['S2 回归底座','36 正例 + 2 checker 负例通过','逐 run 计数、UVM/SVA、独立内存、drain'],
        ['SV01 双边对照','2 次执行 / 6 条轨迹一致','原 SV01 与 UVM SV01'],
        ['隔离 RTL 突变','2 / 2 按预期检出','H1: 1105 ps；H2: 1675 ps'],
        ['S3 必达 cover','14 / 14 命中','四个 way 的三类 dirty 窗口；S/T hit-history 更新']], [112,122,285])
    p('两个核心不变量',sub)
    p('H1：同组 dirty 更新在下一 SVA 采样点必须反映本次更新值。异组读路径仍读取该读组的已知 dirty 位，不能被写组污染。')
    p('H2：普通四路 hit 的新存储历史，必须等于独立 touch4(该组写前历史，实际 HitWay)。未获准写入的组必须保持。期望计算不读取 DUT CurrLRU 或 NextLRU。')
    p('边界：本报告验证历史机制突变与提取 cache 的合法局部窗口；不宣称完整旧 CPU/SoC 历史版本复现。CMO/kill、HPTW 集成和全 set 覆盖收敛仍属于后续阶段。',small)

    page('H1 / 正常版：dirty 数组与读结果同拍更新','01  |  H1_EQ_w0  |  当前修复 RTL')
    p('先通过真实 miss 填满 S=set1、T=set2 的四路。对 S way0 的 word3（0x1058）执行 mask=0x59 的 STORE，E 预备下一次同组 LOAD。STORE-LOAD 的结构准备 bubble 沿用 driver 契约。')
    figure('s3_h1_normal')
    p('1095 ps：CacheEn=1，写组与读组均为 S，SetDirtyWay=1。dirty_s 的 bit0 从 0 变成 1；Dirty way0 同样从 0 变成 1。1096 ps 的 post-NBA 记录确认读结果为 1。')
    p('SVA 在 1105 ps 采样到该更新，检查 Dirty == $past(SetDirtyWay)。随后用独立模型指定的访问历史逐出目标行，核对整行 WB，再 refetch 检查字节合并结果。')
    table([['CPU / STORE','FETCH / WB / ACK','LOAD / WB 比较'],['14 / 1','10 / 1 / 11','13 / 1']], [173,173,173])
    p('H1_EQ_w0-w3 和 H1_NEQ_w0-w3 共 8 个基本配置都已动态通过；EQ_w0 另跑 (2,1,2) bus 延迟。',small)

    page('H1 / 隔离突变：数组已置脏，读结果仍为旧值','02  |  相同 H1_EQ_w0 刺激与 SVA  |  expected-fail')
    p('突变只关闭“设置 dirty 时的同组新值旁路”，保留清 dirty 路径。这样初始化不确定值不会抢先终止，检测目标保持为真实 clean-to-dirty 更新。仓库 DUT 未回退。')
    figure('s3_h1_mutation')
    p('1095 ps：dirty_s bit0 已写成 1，但 Dirty way0 仍是旧值 0。1096 ps 的实际记录仍为 Dirty=0。1105 ps，S3_H1_DIRTY_FORWARD 在下一采样点检出。')
    p('窗口在真实仿真结束处截断，没有人为延伸波形。检出发生在后续 eviction/refetch 前；WB 数据比较负责正常版最终数据闭环，不能代替这个局部时序检查。')
    p('版本门禁、compile/elaboration 均成功；run RC=0，但出现指定 SVA fatal，因此这是成功检出负例，不是正常 DUT PASS。提前 fatal 未到 UVM report phase，最终 UVM severity/DC_SUMMARY 不适用。',small)

    page('H2 / 正常版：保持 S 的历史，释放时写入独立期望','03  |  H2_DIFF_3  |  当前修复 RTL')
    p('S 的显式 hit 历史为 way 0,1,2,3,0，树为 110；T 为 0,1,2,3,1，树为 100。M LOAD 0x4040 命中 S 的 way3，E 预备 0x3080，外部 Stall 保持三拍。')
    figure('s3_h2_normal')
    p('1635 ps 起：CurrLRU 可以通过合法旁路从 110 变成 010，不能要求它在 Stall 下完全 stable。存储 LRUMemory[S] 在保持期间仍为 110。1665 ps 释放时，S 的存储更新为 010。')
    p('touch4(110, way3) 的独立期望是 010：修改 root/right，保留 left=1。010 指向下一 victim way1，而不是 way2。后续 S/T 替换与数据由原独立 Model/SCB 检查。')
    p('图显示同 timestamp 最后的 settled 值；存储写入使用边沿前的操作数。释放边沿后的 CurrLRU/NextLRU 已可能服务后继请求，不能拿它们倒推刚发生的写入。',small)
    table([['CPU / STORE','FETCH / WB / ACK','LOAD / WB 比较'],['32 / 8','12 / 4 / 16','24 / 4']], [173,173,173])

    page('H2 / 隔离突变：T 的左子树位混入 S','04  |  相同 H2_DIFF_3 刺激与 SVA  |  expected-fail')
    p('独立快照仅移除 LRU 地址选择中的 Stall 项。保持期间，当前请求仍是 S way3，但 CurrLRU 装入 T 的 100；随后按 S 的 way3 更新，保留了 T 的 left=0。')
    figure('s3_h2_mutation')
    p('1665 ps：写前 S=110，实际 HitWay=1000。独立 touch4() 算出 010，而 DUT 写入 000。1666 ps 的 post-NBA 记录确认 S=000。1675 ps，S3_H2_LRU_WRITE 检出。')
    p('断言既不要求读地址采用某个 mux，也不使用 DUT NextLRU 当答案。后续新 miss 和错误 cache bus address 只是内部污染的外部表现；此次 SVA 在它们发生前已抓住存储错误。')
    p('普通 hit 更新是该 property 的范围。allocation/write-line 由 SetValid 排除；reset 与有效全局 invalidate 豁免；命中按 onehot 条件限定，异常命中与在途 reset 不属于本次 S3 激励验收范围。',small)

    page('场景矩阵与覆盖义务','05  |  正常与负例数据库保持隔离')
    rows=[['case / 配置','delay','CPU','FETCH','WB','结果']]
    for r in data['s3_results']:
        label=r.get('case_id','PIPELINE_SANITY')
        rows.append([label,','.join(map(str,r['delays'])),r['summary']['cpu_req'],
                     r['summary']['fetch'],r['summary']['wb'],'PASS'])
    table(rows,[157,64,52,65,54,127])
    p('H1 每个 way 的同组 clean-to-dirty、同组 dirty-to-clean、异组已知读对照全部命中；S/T 的 hit-history 写入 cover 均非零。PLRU_DISTINGUISH 通过真实 dirty WB 区分 tree-PLRU 与 true LRU。')
    p('S3 的全局 ASSERT='+str(data['s3_coverage']['metrics']['assert'])+'%，GROUP='+str(data['s3_coverage']['metrics']['group'])+'%。这些是观测指标，不能代替 14 个必达 cover。未访问 set 的新 hit property/cover 属于后续全组覆盖范围。',small)
    p('基线门禁继续要求：36 正例完整计数、零 UVM/SVA 错误、pending/plan 清零；两个旧 checker 负例精确检出；原有 13 条 assertion 逐条真实成功，5 个 cover 非零，GROUP 不低于 89.88%。新增断言改变了全局 ASSERT 分母，当前判定器按原断言清单核对，不把降低后的总分伪装成 100%。',small)

    page('证据索引与可复现入口','06  |  原始 verdict、当前重判和源摘要均保留')
    p('正常动态源快照',sub)
    p(data['normal_source_sha256'],mono)
    p('H1 / H2 隔离突变源快照',sub)
    p(data['h1_source_sha256'],mono);p(data['h2_source_sha256'],mono)
    p('原始 EDA 日志来自编译时源快照。之后的 Python 判定器更新已做单元测试，并逐日志重判；重判严格确认当前 SV/SVH/VH/filelist 的字节摘要与已编译源一致，没有冒充新一次仿真。原始基线总分门禁失败记录保留，当前逐条门禁结果单独存于 baseline_recheck.json。',small)
    p('Linux guest 内复跑',sub)
    for c in ['python scripts/dcache/run.py --suite s3 --wave --out out/NEW_S3',
              'python scripts/dcache/run.py --suite acceptance --out out/NEW_BASELINE',
              'python scripts/dcache/run.py --suite single --test dc_s3_h1_test \\',
              '  --case H1_EQ_w0 --wave --out out/NEW_H1']:
        p(c,mono)
    p('宿主机用 --prepare NEW_DIR --mutation h1|h2 导出独立突变快照；guest 用 --suite s3-mutation --mutation h1|h2 --wave 运行。生产工作树从不应用 mutation。',small)
    p('历史修复依据：<link href="https://github.com/openhwgroup/cvw/commit/8a4868ac57e79c4b06b083dde0e8f3b854c7422f">H1 / 8a4868ac</link>；<link href="https://github.com/openhwgroup/cvw/commit/3137fd7db207472d09ff44bf455f43c831d10a61">H2 / 3137fd7d</link>。本次突变以当前接口恢复相关错误机制，精确 patch 与 hash 随证据保存。',small)
    p('入库索引：tb/dcache/S3_REPORT.md；acceptance/s3_20261003/summary.json、images/、normal/、baseline/、equivalence/、mutation_h1/、mutation_h2/。原始 VCD、VDB 和完整 build 保留在 out/s3_close_20261003_002 及两个 mutation_002 目录。',small)
    p('阶段结束条件',sub)
    p('S3：完成。H1/H2：完成。下一阶段为 S4 的 CMO/合法 kill。该结论仅针对本报告明确的固定四路 cache、合法 E/M 调度与历史机制测试范围。')

    out.parent.mkdir(parents=True,exist_ok=True)
    doc=SimpleDocTemplate(str(out),pagesize=A4,leftMargin=38,rightMargin=38,
                         topMargin=35,bottomMargin=36,title='S3 H1 H2 verification report',author='CVW cache verification')
    def footer(canvas,doc):
        canvas.setStrokeColor(colors.HexColor('#DDE5E9'));canvas.line(38,29,557,29)
        canvas.setFont('CN',8);canvas.setFillColor(ink)
        canvas.drawString(38,16,'CVW D-cache | VCS18 | 2026-10-03')
        canvas.drawRightString(557,16,f'{doc.page}')
    doc.build(story,onFirstPage=footer,onLaterPages=footer)
    print(out)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--evidence',required=True,type=Path);p.add_argument('--out',required=True,type=Path)
    a=p.parse_args();build(a.evidence,a.out)
