import test from 'node:test';
import assert from 'node:assert/strict';
import {standardizeListingTitle as title} from '../functions/_lib/seo-title.js';
test('adds genuine location and category without inventing capacity',()=>{
 assert.equal(title({title:'55 tonluk',city:'Kocaeli',district:'Gebze',category:'crane'}),'Kocaeli Gebze 55 Tonluk Kiralık Vinç');
 assert.equal(title({title:'acil çekici',city:'Konya',district:'Meram',category:'tow'}),'Konya Meram Acil Çekici');
});
test('idempotent and preserves existing facts',()=>{
 const item={title:'35 Ton Vinç',city:'Konya',district:'Meram',category:'crane'};
 const once=title(item);assert.equal(title({...item,title:once}),once);
 assert.equal(title({...item,title:'a'.repeat(115)}),'a'.repeat(115));
});

