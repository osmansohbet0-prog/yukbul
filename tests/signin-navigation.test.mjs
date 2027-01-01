import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const script = readFileSync(new URL('../public/assets/auth.js', import.meta.url),'utf8');
const start = script.indexOf('function goToAccount(');
const end = script.indexOf('function loadGoogle(', start);
assert(start >= 0 && end > start);

function navigate(search) {
  const calls = [];
  const location = {search, replace: dest => calls.push(dest)};
  runInNewContext(script.slice(start,end)+'\ngoToAccount()', {URLSearchParams,location});
  assert.equal(calls.length,1);
  return calls[0];
}

test('Sign-in returns the member to the selected supported page',()=>{
  assert.equal(navigate('?next=%2Filan-ver%2F'),'/ilan-ver/');
  assert.equal(navigate('?next=%2Fhesabim%2F'),'/hesabim/');
  assert.equal(navigate('?mode=register&next=/ilan-ver/'),'/ilan-ver/');
});
test('Sign-in always falls back to the account page for unsupported destinations',()=>{
  for (const next of ['', '/unknown/', 'https://example.invalid/', '/ilan-ver/?test=1', 'account']) {
    assert.equal(navigate('?'+new URLSearchParams({next})), '/hesabim/');
  }
  assert.equal(navigate(''),'/hesabim/');
});
