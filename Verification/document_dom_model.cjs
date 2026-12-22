// An intentionally small XML/DOM test double. Dimensions are synthetic, not device layout.
const fs=require('fs'),vm=require('vm');
const data=JSON.parse(fs.readFileSync(0,'utf8'));
class Node {
 constructor(tag,attrs={}){this.localName=tag;this.tagName=tag.toUpperCase();this.attrs=attrs;this.nodes=[];this.style={};this.dataset={}}
 append(...items){for(const i of items){if(i instanceof Node){i.remove();i.parent=this}this.nodes.push(i)}}
 replaceChildren(...items){this.nodes=[];this.append(...items)}
 remove(){if(this.parent){this.parent.nodes=this.parent.nodes.filter(i=>i!==this);this.parent=null}}
 get children(){return this.nodes.filter(x=>x instanceof Node)}
 get childElementCount(){return this.children.length}
 get textContent(){return this.nodes.map(x=>x instanceof Node?x.textContent:x).join('')}
 set textContent(v){this.nodes=[String(v)]}
 getAttribute(k){return this.attrs[k]??null}
 getElementsByTagNameNS(ns,t){return this.children.flatMap(c=>[...(c.localName===t?[c]:[]),...c.getElementsByTagNameNS(ns,t)])}
 querySelector(t){return this.querySelectorAll(t)[0]}
 querySelectorAll(t){return this.getElementsByTagNameNS('*',t.split('[')[0])}
 matches(t){return t===this.localName}
 get clientHeight(){return parseFloat(this.style.height)||this.scrollHeight}
 get scrollHeight(){
  if(['table','section','div'].includes(this.localName))return this.children.reduce((a,b)=>a+b.scrollHeight,0);
  return this.localName==='tr'?32:this.querySelector('img')?110:Math.max(1,Math.ceil(this.textContent.length/39))*30
 }
 getBoundingClientRect(){return {height:this.scrollHeight}}
 getClientRects(){return [{x:2,y:2,width:10,height:12}]}
 cloneNode(deep){const v=new Node(this.localName,this.attrs);if(deep)for(const i of this.nodes)v.append(i instanceof Node?i.cloneNode(true):i);return v}
 async decode(){}
}
function convert(item){
 if(typeof item==='string')return item;
 const n=new Node(item[0],item[1]);n.append(...item[2].map(convert));return n
}
class DOMParser{parseFromString(text){return convert(data.xml[text])}}
const document={body:new Node('body'),createElement:t=>new Node(t),fonts:{ready:Promise.resolve()},get images(){return this.body.querySelectorAll('img')}};
const ctx=vm.createContext({Node,DOMParser,document});
const source=fs.readFileSync(process.argv[2],'utf8').split('<body><script>')[1].split('</script>')[0];
vm.runInContext(source,ctx);
(async()=>{
 const results=[];
 for(const item of data.items){
  const layout=await ctx.prepare(item),pages=[];
  for(let i=0;i<layout.count;i++){
   const info=await ctx.showPage(i);
   if(info.error)throw Error(info.error);
   pages.push({info,text:document.body.textContent,images:document.images.length})
  }
  results.push({layout,pages})
 }
 process.stdout.write(JSON.stringify(results))
})().catch(e=>{console.error(e);process.exitCode=1})
