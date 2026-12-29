/* In-process transport harness: real chunking, ACKs, SHA, reject/receive logic; not an ICE/WebRTC network test. */
const vm=require('node:vm'),fs=require('node:fs'),{webcrypto,randomBytes,createHash}=require('node:crypto'),assert=require('node:assert/strict');
const source=fs.readFileSync('dist/app.js','utf8');
function peer(label){
 const elements=new Map(); const storage=new Map(); let downloaded;
 const make=()=>({textContent:'',value:'',hidden:false,disabled:false,style:{},classList:{add(){},remove(){},toggle(){}},children:[],addEventListener(){},setAttribute(){},append(...v){this.children.push(...v)},replaceChildren(...v){this.children=v},querySelector(){return null},click(){},select(){}});
 const get=id=>{if(!elements.has(id)){const obj=make();if(['incoming','progress','pair','reset','verify'].includes(id))obj.hidden=true;elements.set(id,obj)}return elements.get(id)};
 const context=vm.createContext({console,TextEncoder,TextDecoder,Uint8Array,ArrayBuffer,Blob,File,crypto:webcrypto,JSON,performance,location:{hash:'',origin:'https://localhost',pathname:'/'},history:{replaceState(){}},sessionStorage:{getItem(){return label},setItem(){}},localStorage:{getItem(k){return storage.get(k)||null},setItem(k,v){storage.set(k,v)},removeItem(k){storage.delete(k)}},navigator:{userAgent:'test'},window:{addEventListener(){}},document:{getElementById:get,createElement:make,createTextNode:s=>s,querySelectorAll:()=>[]},setTimeout:(fn,n)=>{const t=setTimeout(fn,n);if(n>=1000)t.unref();return t},clearTimeout,URL:{createObjectURL(blob){downloaded=blob;return 'blob:test'},revokeObjectURL(){}}});
 vm.runInContext(source,context);
 return {get,context,download:()=>downloaded,exec:s=>vm.runInContext(s,context)};
}
const a=peer('Sender'),b=peer('Receiver');
function channel(target){return{readyState:'open',bufferedAmount:0,send(data){if(typeof data!=='string')this.bufferedAmount+=data.byteLength;setImmediate(()=>{if(typeof data!=='string')this.bufferedAmount-=data.byteLength;target.context.payload=data;target.exec('((message)=>{chain=chain.then(()=>onMessage(message)).catch(e=>{throw e})})(payload)')})}}}
a.context.channel=channel(b);b.context.channel=channel(a);
for(const [x,other] of [[a,'Receiver'],[b,'Sender']])x.exec("dc=channel; connected=true; remoteName='"+other+"';session='test';");
async function until(f,ms=15000){const start=Date.now();while(!f()){if(Date.now()-start>ms)throw Error('timed out');await new Promise(r=>setTimeout(r,10))}}
(async()=>{
 const fixture=randomBytes(16*1024*1024+17);const hash=x=>createHash('sha256').update(x).digest('hex');
 a.context.file=new File([fixture],'fixture.bin');
 await a.exec('offerFile(file)');await until(()=>!b.get('incoming').hidden);await b.exec('rejectFile()');await until(()=>a.get('result').textContent.includes('declined'));
 console.log('PASS receiver explicit rejection');
 await a.exec('offerFile(file)');await until(()=>!b.get('incoming').hidden);await b.exec('acceptFile()');
 await until(()=>a.get('result').textContent.includes('Sent and verified'),30000);await until(()=>b.download());
 const received=Buffer.from(await b.download().arrayBuffer());assert.equal(received.length,fixture.length);assert.equal(hash(received),hash(fixture));
 console.log('PASS transfer protocol 16 MiB+17 byte integrity',hash(received));
 assert.match(a.exec("safeName('../bad\\\\evil.exe')"),/^[^/\\]+$/);console.log('PASS file-name sanitization');
 await a.exec('offerFile(file)');await until(()=>!b.get('incoming').hidden);a.exec("sendCtl({t:'cancel',id:transfer.id});abortLocal('Canceled')");await until(()=>b.get('result').textContent.includes('canceled'));console.log('PASS cancel'); a.exec("showView('settings')");assert.equal(a.get('settings').hidden,false);assert.equal(a.get('transfer').hidden,true);a.exec("showView('history')");assert.equal(a.get('history').hidden,false);a.exec("showView('transfer');fileEnabled(true)");assert.equal(a.get('chooseFiles').disabled,false);a.exec('fileEnabled(false)');assert.equal(a.get('chooseFiles').disabled,true);assert.ok(a.exec('readHistory().some(x=>x.status==="Verified")'));assert.ok(b.exec('readHistory().some(x=>x.status==="Verified")'));console.log('PASS actual view switching, choose-button state, successful local metadata history');
})().catch(err=>{console.error(err);process.exitCode=1});
