"""Run the shipped offline DOM renderer against generated files, outside of iOS.
Needs python-docx, python-pptx, openpyxl, playwright, Pillow and Chromium. Use --model for the Node-based model checks only.
"""
from pathlib import Path

from datetime import datetime
from tempfile import TemporaryDirectory
from zipfile import ZipFile
from base64 import b64encode
from docx import Document
from docx.shared import Inches
from pptx import Presentation
from pptx.util import Inches as P
from openpyxl import Workbook
from PIL import Image
import os,shutil,plistlib,sys
base=Path(__file__).resolve().parents[1]
reader=base/"OwlLuna/Resources/OwlDocumentReader.html"
def generate(d):
    image=d/'sample.png'
    Image.new('RGB',(120,60),(35,108,121)).save(image)
    doc=Document()
    doc.add_heading('测试讲义 · 第一课',1)
    doc.add_paragraph('Read and annotate 课堂笔记').add_run(' + bold').bold=True
    doc.add_picture(str(image),width=Inches(1))
    table=doc.add_table(2,2)
    for i,t in enumerate(['课程','时间','数学','09:00']): table.cell(i//2,i%2).text=t
    doc.add_page_break()
    doc.add_heading('第二课',1)
    for i in range(110):doc.add_paragraph('test %03d'%i)
    doc.save(d/'lecture.docx')
    deck=Presentation()
    for i in [1,2,3]:
        slide=deck.slides.add_slide(deck.slide_layouts[6])
        frame=slide.shapes.add_textbox(P(1),P(1),P(7),P(1)).text_frame
        frame.text=f'Part {i} · 幻灯片'
        frame.paragraphs[0].runs[0].hyperlink.address=f'https://example.org/{i}'
        slide.shapes.add_picture(str(image),P(1),P(2),P(5))
    slides=deck.slides._sldIdLst
    slides.insert(0,slides[-1])
    deck.save(d/'course.pptx')
    wb=Workbook()
    s=wb.active;s.title='预算'
    s.append(['实验',datetime(2026,12,22),.45,100,'=D1*2']);s['C1'].number_format='0%'
    s['P1']='最右列';s['A2']='网页';s['A2'].hyperlink='https://example.org/more'
    for i in range(3,80):s.append(['row%d'%i,i,1,2,3,4,5,6,7])
    wb.create_sheet('隐藏').sheet_state='hidden';wb['隐藏']['A1']='SECRET'
    wb.create_sheet('下周')['C3']='复习'
    wb.save(d/'numbers.xlsx')
    (d/'notes.md').write_text('# 课堂记录\n[详情](#复习)\n[网页](https://example.org/)\n- [x] 记录\n- [ ] 回放\n|时间|课程|\n|---|---|\n|09:00|中文|\n~~~\nlet x = 1\n~~~\n'+'- 测试分页\n'*48+'# 复习\n末尾\n')
    (d/'names.csv').write_text('title,other\r\n"hello, owl","one\ntwo"\r\n"quote ""ok""",=1+2')
    (d/'schedule.tsv').write_text('星期\t安排\n周四\t晚自习')
    image.unlink()
def payload(path):
    kind=path.suffix[1:]
    if kind in ('docx','pptx','xlsx'):
        parts={}
        with ZipFile(path) as z:
            for name in z.namelist():
                if not name.startswith(('ppt/','word/','xl/')): continue
                if name.endswith(('.xml','.rels')):parts[name]=z.read(name).decode()
                elif name.endswith('.png'):parts[name]='data:image/png;base64,'+b64encode(z.read(name)).decode()
    else:parts={'text':path.read_text()}
    return dict(kind=kind,parts=parts,title=path.stem)
def check(d):
    from playwright.sync_api import sync_playwright
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=os.getenv('OWL_CHROMIUM'),args=['--no-sandbox'])
        p=browser.new_page(viewport={'width':768,'height':1024})
        requests=[]
        p.route('**/*',lambda route: (requests.append(route.request.url),route.abort()))
        p.set_content(reader.read_text())
        def render(obj):
            meta=p.evaluate('x=>prepare(x)',obj)
            assert 'error' not in meta,meta
            p.set_viewport_size({k:meta[k] for k in ['width','height']})
            texts=[];links=[];images=[]
            for i in range(meta['count']):
                info=p.evaluate('i=>showPage(i)',i)
                assert 'error' not in info,info
                texts.append(p.locator('article').inner_text())
                links.extend(item['to'] for item in info['links'])
                images.append(p.locator('img').count())
                assert p.evaluate('document.querySelector("article").scrollWidth <= innerWidth + 1')
            print('PASS layout',obj['kind'],len(texts),'pages',len(links),'link rects',sum(images),'images')
            return texts,links,images
        for path in sorted(d.iterdir()):
            obj=payload(path);k=obj['kind']
            texts,links,images=render(obj);s='\n'.join(texts)
            if k=='pptx':
                assert len(texts)==3 and all(f'Part {i}' in t for i,t in zip([3,1,2],texts)),texts
                assert images==[1,1,1] and 'https://example.org/3' in links
            if k=='docx':
                assert images[0]==1 and '数学' in texts[0] and '第二课' in texts[1]
                obj['parts']['word/document.xml']=obj['parts']['word/document.xml'].replace('<w:body>','<w:body><w:sdt><w:sdtContent>').replace('</w:body>','</w:sdtContent></w:sdt></w:body>')
                wrapped,_,pictures=render(obj)
                assert wrapped==texts and pictures==images
                assert all(s.count('test %03d'%i)==1 for i in range(110))
            if k=='xlsx':
                assert all(x in s for x in ['预算','下周','2026-12-22','45%','=D1*2','最右列','row79','复习']) and 'SECRET' not in s,s[:300]
                assert 'https://example.org/more' in links
            if k=='md':
                target=next(i for i,t in enumerate(texts) if '复习' in t and '末尾' in t)
                assert target>0 and '☑' in s and target in links and 'https://example.org/' in links
            if k=='csv':assert all(x in s for x in ['hello, owl','one\ntwo','quote "ok"','=1+2'])
            if k=='tsv':assert '晚自习' in s
        security=dict(kind='md',title='literal',parts={'text':'<script>alert(1)</script>\n![n](https://example.org/image.png)\n[bad](javascript:alert(1))'})
        texts,links,images=render(security)
        assert images==[0] and links==['https://example.org/image.png'] and not requests
        for bad in [dict(kind='docx',parts={}),dict(kind='md',parts={'text':'  '}),dict(kind='csv',parts={'text':'"unclosed'}),dict(kind='xlsx',parts={'xl/workbook.xml':'<!DOCTYPE bad>'})]:
            assert 'error' in p.evaluate('x=>prepare(x)',dict(bad,title='bad'))
        browser.close()
    print('PASS content, order, formulas, links, no network and invalid input checks')

def verify_routes():
    lib=base/'OwlLuna/Library'
    with (base/'Config/Info.plist').open('rb') as f: info=plistlib.load(f)
    assert 'net.daringfireball.markdown' in info['CFBundleDocumentTypes'][0]['LSItemContentTypes']
    for filename,tokens in [('ShelfView',['library.new.importOffice','store.importShelfFile','queueDocuments']),('LibraryStore',['importOfficeDocument(from: url','package.importAsset','OwlDocumentImport.convert','PDFImport.pages','owlSourceDocument']),('OwlABLibrary',['OwlDocumentSourceSection']),('OwlDocumentImport',['createPDF(configuration:','annotation.destination','quickLookPreview'])]:
        assert all(token in (lib/(filename+'.swift')).read_text() for token in tokens)
    print('PASS Swift source and plist wiring (static only)')
def model(folder):
    import subprocess,json
    from xml.dom import minidom
    def obj(n):
        if n.nodeType in (3,4):return n.data
        keys=dict(n.attributes.items()) if n.attributes else {}
        return [n.localName or 'root',keys,[obj(child) for child in n.childNodes if child.nodeType in (1,3,4)]]
    raw={'items':[],'xml':{}}
    for name in ('lecture.docx','course.pptx','numbers.xlsx','notes.md','names.csv','schedule.tsv'):
        x=payload(folder/name)
        for key,v in x['parts'].items():
            if key.endswith(('.rels','.xml')):
                token='xml'+str(len(raw['xml']))
                raw['xml'][token]=obj(minidom.parseString(v))
                x['parts'][key]=token
        raw['items'].append(x)
    raw['items'].extend([dict(kind='docx',parts={}),dict(kind='csv',parts={'text':'"unclosed'}),dict(kind='md',parts={'text':'   '}),dict(kind='md',parts={'text':'![img](https://example.org/x)\n[bad](javascript:alert(1))\n<script>bad()</script>'})])
    output=subprocess.run(['node',str(base/'Verification/document_dom_model.cjs'),str(reader)],input=json.dumps(raw),capture_output=True,text=True)
    if output.returncode:raise RuntimeError(output.stderr)
    for j,res in enumerate(json.loads(output.stdout)):
        if 6<=j<=8:
            assert 'error' in res['layout'],res
            continue
        assert 'error' not in res['layout'],res
        pages=res['pages']
        texts=[p['text'] for p in pages];s='\n'.join(texts)
        links=[l['to'] for p in pages for l in p['info']['links']]
        images=sum(p['images'] for p in pages)
        if j==0:
            assert '数学' in texts[0] and '第二课' in texts[1] and images==1
            assert all(s.count('test %03d'%i)==1 for i in range(110))
        if j==1:
            assert len(pages)==3 and all(f'Part {i}' in t for i,t in zip([3,1,2],texts)),texts
            assert images==3 and 'https://example.org/3' in links
        if j==2:
            assert all(x in s for x in ['预算','下周','2026-12-22','45%','=D1*2','最右列','row79','复习']) and 'SECRET' not in s,s[:300]
            assert 'https://example.org/more' in links
        if j==3:
            assert "末尾" in s and "☑" in s and 1 in links and "https://example.org/" in links,links
        if j==4:assert all(x in s for x in ['hello, owl','one\ntwo','quote "ok"','=1+2']),s
        if j==5:assert '晚自习' in s
        if j==9:assert images==0 and links==['https://example.org/x'] and '<script>' in s
        print('PASS document model',raw['items'][j]['kind'],len(links),'links',images,'images')
    print('PASS malformed/empty documents rejected. Synthetic DOM only, no PDF capture or device layout.')

if __name__=='__main__':
    with TemporaryDirectory() as temp:
        folder=Path(temp);generate(folder);model(folder);verify_routes()
        if "--model" in sys.argv:sys.argv.remove("--model")
        else:check(folder)
        if len(sys.argv)>1:shutil.copytree(folder,sys.argv[1],dirs_exist_ok=True)
