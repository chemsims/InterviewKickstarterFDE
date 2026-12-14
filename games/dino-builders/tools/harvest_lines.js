const {chromium}=require('playwright');
(async()=>{const b=await chromium.launch();const p=await b.newPage();
await p.goto('file:///tmp/claude-0/s/144139701945/scratchpad/harvest.html');
const r=await p.evaluate(()=>{const out={};const G=window.__GEN;
 for(const k of Object.keys(G))for(let L=0;L<3;L++)for(let i=0;i<4000;i++){const q=G[k](L);
  for(const f of ['prompt','ask','confirm','hint','countSay','answer'])if(q[f]!=null)out[f+'|'+q[f]]=1;}
 return Object.keys(out)});
require('fs').writeFileSync('harvest.json',JSON.stringify(r,null,0));
const by={};r.forEach(x=>{const f=x.split('|')[0];by[f]=(by[f]||0)+1});console.log(by);
console.log(r.filter(x=>x.startsWith('answer|')).map(x=>x.slice(7)).sort((a,b)=>a-b).join(','));
console.log(r.filter(x=>!x.startsWith('answer')).slice(0,25).join('\n'));await b.close()})();
