import * as roadside from '../functions/api/roadside/position.js';
import * as nearby from '../functions/api/ai/nearby.js';
import {json} from '../functions/_lib/core.js';

// Isolated API-only deployment: never serves or rewrites website, admin, or static assets.
export default {
 async fetch(request, env, ctx) {
  const path=new URL(request.url).pathname;
  const method=request.method;
  let handler;
  if(path==='/api/roadside/position') handler=method==='GET'?roadside.onRequestGet:method==='POST'?roadside.onRequestPost:null;
  else if(path==='/api/ai/nearby') handler=method==='POST'?nearby.onRequestPost:null;
  else return json({error:'Bulunamadı.'},404);
  if(!handler)return json({error:'Yöntem desteklenmiyor.'},405);
  const response=await handler({request,env,ctx});
  const result=new Response(response.body,response);
  result.headers.set('x-robots-tag','noindex, nofollow');
  result.headers.set('x-frame-options','DENY');
  result.headers.set('content-security-policy',"default-src 'none'; frame-ancestors 'none'");
  result.headers.set('referrer-policy','no-referrer');
  return result;
 }
};
