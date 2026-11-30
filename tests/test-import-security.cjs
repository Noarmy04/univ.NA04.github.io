const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),{stripTypeScriptTypes}=require('node:module');
let handler,upstream=0;
const code=fs.readFileSync(require('node:path').join(__dirname,'../backend/everytime-import/index.ts'),'utf8').replace("import './everytime-model.js';",'');
vm.runInNewContext(stripTypeScriptTypes(code),{EverytimeModel:require('../everytime-model.js'),Deno:{serve:f=>handler=f},Request,Response,TextEncoder,TextDecoder,URLSearchParams,AbortSignal,crypto,fetch:async()=>{upstream++;throw Error('upstream must not be reached');}});
(async()=>{
 let pulls=0,cancelled=false;
 const body=new ReadableStream({pull(c){pulls++;c.enqueue(new Uint8Array(1024));if(pulls===100)c.close();},cancel(){cancelled=true;}});
 const r=await handler(new Request('https://owned.test/import',{method:'POST',headers:{authorization:'Bearer test'},body,duplex:'half'}));
 assert.equal(r.status,413);assert(cancelled,'oversized body reader must be cancelled');assert(pulls<10,'must reject before buffering the entire request');assert.equal(upstream,0);
 for(const url of ['https://127.0.0.1/@abcdefghijk','http://169.254.169.254/@abcdefghijk','https://everytime.kr.evil.test/@abcdefghijk']){
   const x=await handler(new Request('https://owned.test/import',{method:'POST',headers:{authorization:'Bearer test'},body:JSON.stringify({url})}));assert.equal(x.status,400);
 }
 assert.equal(upstream,0);console.log('Import security passed: bounded request streaming and SSRF URL rejection without upstream requests.');
})().catch(e=>{console.error(e);process.exitCode=1;});
