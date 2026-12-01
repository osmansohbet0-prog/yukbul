// Turkey-first phone normalization; preserve explicitly international numbers.
export function contactNumber(value) {
  const raw=String(value??'').trim();
  if(!raw||!/^(?:\+|00)?[0-9 ()-]+$/.test(raw))return null;
  let digits=raw.replace(/\D/g,'');
  if(raw.startsWith('00'))digits=digits.slice(2);
  else if(!raw.startsWith('+')){
    if(/^0[2-589][0-9]{9}$/.test(digits))digits='90'+digits.slice(1);
    else if(/^[2-589][0-9]{9}$/.test(digits))digits='90'+digits;
    else if(!/^90[2-589][0-9]{9}$/.test(digits))return null;
  }
  if(!/^[1-9][0-9]{7,14}$/.test(digits))return null;
  if(digits.startsWith('90')&&!/^90[2-589][0-9]{9}$/.test(digits))return null;
  return {tel:'+'+digits,whatsapp:digits};
}
