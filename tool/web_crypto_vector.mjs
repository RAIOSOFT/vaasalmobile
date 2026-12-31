// Produces test/fixtures/web_crypto.json with the same WebCrypto calls as the web app's EncryptionService.
// Run: node tool/web_crypto_vector.mjs
import { webcrypto as crypto } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
const enc = new TextEncoder(), b64 = b => Buffer.from(b).toString('base64');
const uid = 'fixtureUid0123456789abcdefgh', plaintext = 'Electricity bill ₹1,250';
const base = await crypto.subtle.importKey('raw', enc.encode(uid), 'PBKDF2', false, ['deriveKey']);
const master = await crypto.subtle.deriveKey(
  { name: 'PBKDF2', salt: enc.encode('vaasal-tharaai-document-encryption-v1'), iterations: 100_000, hash: 'SHA-256' },
  base, { name: 'AES-KW', length: 256 }, false, ['wrapKey', 'unwrapKey']);
const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, true, ['encrypt', 'decrypt']);
const iv = crypto.getRandomValues(new Uint8Array(12));
mkdirSync('test/fixtures', { recursive: true });
writeFileSync('test/fixtures/web_crypto.json', JSON.stringify({
  uid, plaintext, iv: b64(iv),
  rawKey: b64(await crypto.subtle.exportKey('raw', key)),
  wrappedKey: b64(await crypto.subtle.wrapKey('raw', key, master, 'AES-KW')),
  ciphertext: b64(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, enc.encode(plaintext))),
}, null, 2) + '\n');
