import test from 'node:test';
import assert from 'node:assert/strict';
import {contactNumber} from '../functions/_lib/contact-number.js';
test('normalizes Turkish national and international formats',()=>{
  for(const raw of ['0532 123 45 67','5321234567','+90 (532) 123 45 67','00905321234567','905321234567']){
    assert.deepEqual(contactNumber(raw),{tel:'+905321234567',whatsapp:'905321234567'});
  }
});
test('normalizes Turkish non-geographic numbers',()=>{
  assert.deepEqual(contactNumber('0850 123 45 67'),{tel:'+908501234567',whatsapp:'908501234567'});
});
test('rejects malformed or empty numbers',()=>{
  for(const raw of ['',null,'12345','12345678','+90 123','abc','0532 123 45'])assert.equal(contactNumber(raw),null);
});
test('preserves explicitly international numbers',()=>{
  assert.deepEqual(contactNumber('+49 151 12345678'),{tel:'+4915112345678',whatsapp:'4915112345678'});
});
