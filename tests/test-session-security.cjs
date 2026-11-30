const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync(require('node:path').join(__dirname,'../anonymous.js'),'utf8');
function harness(saved,fail=false){
  let requests=0,stored=saved;const pending=[];
  const context={window:{NA04_BACKEND:{url:'https://backend.test',publishableKey:'public'}},Date,AbortSignal,
    localStorage:{getItem:()=>stored?JSON.stringify(stored):null,setItem:(_,v)=>{stored=JSON.parse(v);}},
    fetch:()=>{requests++;return new Promise(resolve=>pending.push(()=>resolve({ok:!fail,json:async()=>({access_token:'token-'+requests,refresh_token:'refresh',expires_in:3600})})));}};
  const identity=vm.runInNewContext('(function(){'+source.slice(0,source.indexOf('  window.NA04LoadCourseRatings'))+'return identity;}})()',context);
  return {identity,flush:()=>{while(pending.length)pending.shift()();},count:()=>requests};
}
(async()=>{
  for(const saved of [null,{access_token:'expired',refresh_token:'refresh',expires_at:0}]){
    const h=harness(saved),batch=Array.from({length:8},()=>h.identity());
    assert.equal(h.count(),1,'concurrent calls must use a single signup/refresh');h.flush();
    assert.equal(new Set(await Promise.all(batch)).size,1);await h.identity();assert.equal(h.count(),1);
  }
  const h=harness(null,true),failed=h.identity();h.flush();await assert.rejects(failed);const retry=h.identity();assert.equal(h.count(),2);h.flush();await assert.rejects(retry);
  console.log('Session security passed: concurrent signup/refresh deduplicated, cached identity retained, failure retry works.');
})().catch(e=>{console.error(e);process.exitCode=1;});
