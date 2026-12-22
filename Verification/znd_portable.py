"""Independent consistency audit and optional local, static guitar-workbook PDF.
CLI: python3 Verification/znd_portable.py source.zndpz [output.pdf]
Requires PyMuPDF and Pillow. Does not execute Swift. Never follows document URLs.
"""
from ZNDSampleVerify import nodes,strings,blob_pdf,blob_png
import fitz,struct,uuid,collections,sys,zipfile,math,io,json,urllib.parse,os
from pathlib import Path
from PIL import Image

def u(d,i):return struct.unpack_from('<I',d,i)[0]
def floats(d,i,n):return struct.unpack_from('<'+'f'*n,d,i)
def rgb(b):return tuple(max(0,min(1,x))for x in floats(b,61,3))
def paper(data):
    a=87+u(data,81)
    if data[a-1]:
        assert u(data,a)==100
        a+=4+u(data,a+4)
    assert u(data,a+8)==123
    return struct.unpack_from('<ii',data,a)

def track(c,b):
    n0=212 if c==10 else 208
    n=u(b,n0)
    assert u(b,n0-28)==73 and u(b,n0-12)==73
    assert 1<=n<=100000 and len(b)==n0+(14 if c==10 else 6)+n*28
    assert 0<floats(b,73,1)[0]<=256 and all(0<=x<=1 for x in (*floats(b,61,3),*floats(b,127,1)))
    points=[floats(b,n0+12+28*k,2)for k in range(n)]
    x0,y0,x1,y1=struct.unpack_from('<dddd',b,83)
    assert all(x0-.01<=x<=x1+.01 and y0-.01<=y<=y1+.01 for x,y in points)
    return points

def resolve(b,ids,skip):
    for _,val in strings(b,0,len(b))[skip:]:
        val=val.strip()
        if val.startswith(('https://','http://')):return ('uri',val)
        if val.startswith('x-zoomnotes'):
            val=next((v for k,v in urllib.parse.parse_qsl(urllib.parse.urlsplit(val).query) if k.lower() in ('page','pageid','pageuuid')),'')
        try:uid=uuid.UUID(val).bytes
        except ValueError:continue
        if uid in ids:return ('page',ids[uid])
    return None

def audit(src,dest=None):
    if dest and (Path(dest).exists() or Path(dest).is_symlink() or Path(dest).suffix.lower() != '.pdf'):
        raise ValueError('Choose a new PDF filename. Existing files are never replaced.')
    if not __debug__:
        raise RuntimeError('Safety and consistency checks require Python assertions enabled')
    z=zipfile.ZipFile(src)
    assert z.testzip() is None
    top=z.read('DocTopLevel.doctl')
    registry=nodes(top)
    files={uuid.UUID(Path(k).stem).bytes:k for k in z.namelist() if k.endswith(('.pdfdoc','.pdfpge','.pge'))}
    def ordered(cls):return [top[a+61:a+77] for a,c,l,n in registry if c==cls]
    ids={key:i for i,key in enumerate(ordered(106))}
    assert len(ids)==len(ordered(106))==sum(k.endswith('.pge') for k in files.values())
    docs=[]
    for key in ordered(131):
        d=z.read(files[key]);a,b=blob_pdf(d)
        docs.append(fitz.open(stream=d[a:b],filetype='pdf'))
    assert len(docs)==sum(k.endswith('.pdfdoc') for k in files.values())
    result=collections.Counter(pages=len(ids),documents=len(docs))
    refs=[[] for d in docs]
    inks=set();targets=set();extra=collections.Counter();templates={};pages=[]
    for key,i in ids.items():
        p=z.read(files[key]);slot,index=paper(p)
        size=(595.276,841.89)
        if slot>=0:
            assert slot<len(docs) and 0<=index<len(docs[slot])
            refs[slot].append(index)
            result['mapped']+=1
            size=tuple(docs[slot][index].rect)[2:]
        else:
            assert index==-1
            if p[86+u(p,81)]:size=floats(p,147+u(p,81),2)
        base=fitz.Rect(0,0,*size);bounds=fitz.Rect(base)
        objects=[]
        for a,c,l,_ in nodes(p):
            if c in (106,123,122,109,30,31):continue
            b=p[a:a+l+4];value=None
            if c in (10,12):
                value=track(c,b)
                result['stroke_records']+=1;result['samples']+=len(value);inks.add(i)
                if any(x<0 or y<0 or x>size[0] or y>size[1] for x,y in value):
                    result['outside_strokes']+=1
            elif c==26:
                ref=b[208:224]
                if ref not in templates:
                    t=z.read(files[ref]);ta,tb=blob_png(t);templates[ref]=t[ta:tb]
                    Image.open(io.BytesIO(templates[ref])).verify()
                value=templates[ref];result['placed_templates']+=1
            elif c in (15,18):
                value=b[208:208+u(b,204)]
                img=Image.open(io.BytesIO(value));img.verify()
                result['images' if c==15 else 'posters']+=1
                if img.format=='PNG':result['png']+=1
            elif c in (23,14):
                value=resolve(b,ids,int(c==14))
                if c==23:
                    if value is None:result["missing_link_target"]+=1
                    assert 1<=u(b,184)<=512
                if value:
                    result[value[0]+'_links']+=1
                    if value[0]=='page':targets.add(value[1])
                if c==14:result['text']+=1
            elif c in (24,28):
                result['shape' if c==24 else 'sound']+=1
            else:extra[c]+=1;continue
            if dest:
                assert c not in (18,24,28),'PDF export path does not cover this object'
                rect=fitz.Rect(struct.unpack_from('<dddd',b,83))
                assert rect.is_valid and all(abs(v)<100000 for v in rect)
                bounds.include_rect(rect)
                objects.append((a,c,b,rect,value))
        if dest:
            for k,v in enumerate(list(bounds)):
                if abs(v-base[k])<1:bounds[k]=base[k]
                else:bounds[k]=v+(-10 if k<2 else 10)
            if bounds!=base:result['expanded']+=1
            pages.append((slot,index,base,bounds,objects))
    result['ink_pages']=len(inks);result['distinct_targets']=len(targets)
    print(json.dumps(dict(stats=result,unclassified=extra,pdfs=[dict(pages=len(d),uses=len(r),distinct=len(set(r))) for d,r in zip(docs,refs)])))
    if dest:
        assert len(pages)==134 and len(docs)==4
        output=fitz.open();links=[];images={}
        font=fitz.Font('china-s')
        for i,(slot,idx,base,bounds,objects) in enumerate(pages):
            p=output.new_page(width=bounds.width,height=bounds.height)
            def at(x,y):return fitz.Point(x-bounds.x0,y-bounds.y0)
            def shift(r):return fitz.Rect(at(r.x0,r.y0),at(r.x1,r.y1))
            if bounds!=base:
                p.draw_rect(p.rect,fill=(.95,.96,.965),color=None)
                p.draw_rect(shift(base),fill=(1,1,1),color=None)
            if slot>=0:p.show_pdf_page(shift(base),docs[slot],idx)
            for a,c,b,r,v in sorted(objects,key=lambda o:(o[1] in (10,12,14),o[0])):
                if c in (10,12):
                    pts=[at(x,y)for x,y in v]
                    thick=floats(b,73,1)[0]
                    alpha=floats(b,127,1)[0]
                    if len(pts)<2 or all(q==pts[0]for q in pts):
                        p.draw_circle(pts[0],thick/2,fill=rgb(b),color=None,fill_opacity=alpha)
                    else:p.draw_polyline(pts,color=rgb(b),lineCap=1,lineJoin=1,width=thick,stroke_opacity=alpha)
                if c in (15,26):
                    target=shift(r)
                    images[v]=p.insert_image(target,stream=v,keep_proportion=False,xref=images.get(v,0))
                if c==14:
                    text=strings(b,0,len(b))[0][1]
                    writer=fitz.TextWriter(p.rect)
                    rect=shift(r)
                    if len(text)<6:writer.append(at(r.x0,r.y0+r.height*.78),text,font=font,fontsize=r.height*.78)
                    else:
                        for fs in [10,9,8,7,6]:
                            writer=fitz.TextWriter(p.rect)
                            overflow=writer.fill_textbox(rect,text,font=font,fontsize=fs,warn=None)
                            if not overflow:break
                        assert not overflow
                    writer.write_text(p,color=rgb(b))
                if c in (23,14) and v:
                    area=shift(r)&p.rect
                    assert not area.is_empty
                    links.append((i,area,*v))
            p.clean_contents()
        for i,area,kind,v in links:
            desc=dict(kind=fitz.LINK_GOTO,page=v,to=fitz.Point(0,0)) if kind=='page' else dict(kind=fitz.LINK_URI,uri=v)
            output[i].insert_link(dict(desc,**{'from':area}))
        output.set_toc([[1,'第 %d 页'%(i+1),i+1]for i in sorted(inks|{0,1,121,133})])
        output.save(dest,garbage=3,deflate=True)
        output.close()
        after=fitz.open(dest)
        assert len(after)==len(ids)
        expected=collections.Counter((i,kind,v)for i,area,kind,v in links)
        actual=collections.Counter((p.number,'uri' if 'uri' in link else 'page',link.get('uri',link.get('page')))for p in after for link in p.get_links())
        assert actual==expected,(len(actual),len(expected))
        for p in after:
            pix=p.get_pixmap(matrix=fitz.Matrix(.16,.16))
            assert pix.width>0 and pix.height>0
        print('PASS PDF reload: pages, render and all link targets',len(after),len(links))
if __name__=='__main__':audit(*sys.argv[1:])
