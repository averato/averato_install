// The installer's setup steps that talk to the Ledger (run in the gateway's image, which has ethers):
//   node setup-parts.mjs merchant-key   a demo shop for the POS: its owner (a new wallet), the company, and a merchant key
//                                       for "Till 1" -> /state/pos/merchant-key (0600), /state/pos/shop.json (0600)
//   node setup-parts.mjs support-key    a support key for the support bridge -> /state/support/support-key (0600)
// Each step is done once: if its file exists, it is left as it is.
// Env: LEDGER_URL (http://ledger:8783), JWT_SECRET (the installation's own, from state/secrets.env).
import fs from 'node:fs'
import path from 'node:path'
import crypto from 'node:crypto'
import { Wallet } from 'ethers'

const LEDGER = process.env.LEDGER_URL || 'http://ledger:8783'
const SECRET = process.env.JWT_SECRET
if (!SECRET) throw new Error('JWT_SECRET is required')

const b64u = (b) => Buffer.from(b).toString('base64url')
function token(claims) {
  const h = b64u(JSON.stringify({ alg: 'HS256', typ: 'JWT' }))
  const now = Math.floor(Date.now() / 1000)
  const p = b64u(JSON.stringify({ ...claims, iat: now, exp: now + 600 }))
  return `${h}.${p}.${b64u(crypto.createHmac('sha256', SECRET).update(`${h}.${p}`).digest())}`
}
const admin = () => token({ sub: 'averato-installer', roles: ['platform.admin'] })
const service = () => token({ sub: 'averato-installer', roles: ['service.installer'] })

async function api(method, p, body, tok) {
  const r = await fetch(LEDGER + p, { method, body: body ? JSON.stringify(body) : undefined,
    headers: { 'content-type': 'application/json', ...(tok ? { authorization: `Bearer ${tok}` } : {}),
               ...(method === 'POST' ? { 'idempotency-key': crypto.randomUUID() } : {}) } })
  const j = await r.json().catch(() => ({}))
  if (!r.ok) throw new Error(`${method} ${p}: ${r.status} ${j.code ?? ''} ${j.detail ?? ''}`)
  return j
}
const secretFile = (file, text) => {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 })
  fs.writeFileSync(file, text, { mode: 0o600 })
  fs.chmodSync(file, 0o600)
}

async function merchantKey() {
  const keyFile = '/state/pos/merchant-key'
  if (fs.existsSync(keyFile)) return console.log('pos: merchant key already there')
  const w = Wallet.createRandom()
  const owner = await api('POST', '/v1/participants', { type: 'person', external_id: `installer:shop-owner:${w.address}`,
                                                        display_name: 'Demo shop owner', eth_address: w.address }, service())
  const c = await api('POST', '/v1/citizen/challenge', { eth_address: w.address })
  const s = await api('POST', '/v1/citizen/session', { nonce: c.nonce, signature: await w.signMessage(c.message) })
  const shop = await api('POST', '/v1/companies', { name: 'Demo Shop', address: 'Demo street 1' }, s.token)
  const k = await api('POST', '/v1/merchant-keys', { payee_id: shop.participant_id, label: 'Till 1' }, s.token)
  secretFile('/state/pos/shop.json', JSON.stringify({ owner: { participant_id: owner.participant_id, wallet_key: w.privateKey },
                                                      shop: { participant_id: shop.participant_id, name: 'Demo Shop' } }, null, 2) + '\n')
  secretFile(keyFile, k.key + '\n')
  console.log(`pos: demo shop ${shop.participant_id}, merchant key ${k.key_id} (in state/pos, 0600)`)
}

async function supportKey() {
  const keyFile = '/state/support/support-key'
  if (fs.existsSync(keyFile)) return console.log('support: support key already there')
  const k = await api('POST', '/v1/admin/support-keys', { label: 'Support assistant' }, admin())
  secretFile(keyFile, k.key + '\n')
  console.log(`support: support key ${k.key_id} (in state/support, 0600)`)
}

const steps = { 'merchant-key': merchantKey, 'support-key': supportKey }
const step = steps[process.argv[2]]
if (!step) { console.error('usage: node setup-parts.mjs merchant-key | support-key'); process.exit(2) }
await step()
