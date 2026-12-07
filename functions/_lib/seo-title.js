export function standardizeListingTitle(item) {
  const clean = value => String(value ?? '').trim().replace(/\s+/gu, ' ');
  const key = value => clean(value).toLocaleLowerCase('tr').normalize('NFD').replace(/\p{M}/gu, '').replace(/ı/g, 'i');
  const contains = (text, phrase) => (' ' + key(text).replace(/[^a-z0-9]+/g, ' ') + ' ').includes(' ' + key(phrase).replace(/[^a-z0-9]+/g, ' ') + ' ');
  const labels = {crane:'Kiralık Vinç',tow:'Oto Kurtarıcı ve Yol Yardım',basket:'Sepetli Vinç',machine:'İş Makinesi',lift:'Nakliyat Asansörü',manlift:'Manlift',mobile_tire:'Mobil Lastikçi',operator:'Operatör'};
  const aliases = {crane:['vinç','hiyap'],tow:['çekici','kurtarıcı','yol yardım'],basket:['sepetli','platform'],machine:['makine','forklift','kepçe'],lift:['asansör'],manlift:['manlift'],mobile_tire:['lastik','lastikçi'],operator:['operatör']};
  const original = clean(item.title);
  if (!original || !labels[item.category]) return original;
  const title = original === original.toLocaleLowerCase('tr')
    ? original.replace(/(^|\s)\p{L}/gu, c => c.toLocaleUpperCase('tr'))
    : original;
  const location = [clean(item.city), clean(item.district)].filter((v,i,a) => v && a.indexOf(v)===i);
  const prefix = location.filter(v => !contains(title,v)).join(' ');
  const category = aliases[item.category].some(v => contains(title,v)) ? '' : labels[item.category];
  const result = [prefix,title,category].filter(Boolean).join(' ');
  // Do not truncate factual details, change category, or insert inferred claims.
  return result.length <= 120 ? result : original;
}

