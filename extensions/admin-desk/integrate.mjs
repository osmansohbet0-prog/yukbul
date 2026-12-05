// Apply the admin extension to a local export of the active multipart Worker.
// No Cloudflare API calls are made by this build step.
import {readFile,writeFile,mkdir,readdir,cp} from 'node:fs/promises';
import {resolve,join,relative,isAbsolute,sep} from 'node:path';
import {fileURLToPath} from 'node:url';
import {previewClient} from './router.mjs';
const dir=fileURLToPath(new URL('.',import.meta.url));
export async function readAssets(){
  const names={html:'view.html',css:'panel.css',client:'panel.js',nav:'nav.js'};
  return Object.fromEntries(await Promise.all(Object.entries(names).map(async ([k,v])=>[k,await readFile(join(dir,v),'utf8')])));
}
function once(text,old,value){
  if(text.split(old).length!==2)throw Error('Canlı bileşenin yapısı değişti: '+old.slice(0,64));
  return text.replace(old,()=>value);
}
export function integrate(main,renewals){
  const readConst=n=>{const line=main.split('\n').find(x=>x.startsWith('const '+n+' = '));if(!line)throw Error('Üye ödeme bileşeni eksik: '+n);return JSON.parse(line.slice(line.indexOf('=')+1).trim().replace(/;$/,''));};
  const line=main.split('\n').find(l=>l.trim().startsWith(': "<section id=\\"v222-renewals'));
  if(!line)throw Error('Üye ödeme alanı bulunamadı.');
  const member={client:readConst('v222PanelScript'),css:readConst('v222PanelCss'),panel:JSON.parse(line.trim().slice(2))};
  previewClient(member.client);
  const fixed=once(renewals,'const {request,env:{DB:db}} = context;','const {request,env} = context; const db=env.DB;');
  if(!fixed.includes('function validatedIban(')||!fixed.includes('const PAYEE ='))throw Error('Ödeme ayarları değişti.');
  const helper="\nexport function deskPaymentTerms(env){const iban=validatedIban(env.RENEWAL_IBAN);return {price:PRICE,regular_price:REGULAR_PRICE,payment:iban?{recipient:PAYEE,iban}:null};}\n";
  const wrapped=once(main,'export default withAvatarLayout(','const beforeAdminDesk = withAvatarLayout(');
  return {member,renewals:fixed+helper,main:wrapped+"\nimport {withDesk} from './desk-router.mjs';\nimport {deskPaymentTerms} from './renewals.mjs';\nimport {assets,member} from './desk-assets.mjs';\nexport default withDesk(beforeAdminDesk,{adminAccess:v222RequireAdmin,terms:deskPaymentTerms,assets,member});\n"};
}
export async function build(source,out){
  source=resolve(source);out=resolve(out);
  const rel=relative(source,out);
  if(!isAbsolute(rel)&&rel!=='..'&&!rel.startsWith('..'+sep))throw Error('Ayrı bir çıktı dizini seçin.');
  const mainName='university-worker.js',renew='renewals.mjs';
  const [main,ren,assets]=await Promise.all([readFile(join(source,mainName),'utf8'),readFile(join(source,renew),'utf8'),readAssets()]);
  const result=integrate(main,ren);
  await mkdir(out,{recursive:true});if((await readdir(out)).length)throw Error('Çıktı dizini boş olmalı.');
  await cp(source,out,{recursive:true});
  await writeFile(join(out,mainName),result.main);await writeFile(join(out,renew),result.renewals);
  await cp(join(dir,'router.mjs'),join(out,'desk-router.mjs'));await cp(join(dir,'desk-data.mjs'),join(out,'desk-data.mjs'));
  await writeFile(join(out,'desk-assets.mjs'),'export const assets='+JSON.stringify(assets)+';\nexport const member='+JSON.stringify(result.member)+';\n');
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){if(process.argv.length!==4)throw Error('node integrate.mjs SOURCE_DIR OUTPUT_DIR');await build(process.argv[2],process.argv[3]);}
