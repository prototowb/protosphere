#!/usr/bin/env node
/**
 * Local helper for "sign in to apps with Protosphere" (PTSPH-213).
 *
 * Registers, lists or deletes OAuth clients on the LOCAL Supabase stack
 * through the Auth admin API. On a hosted project, use the dashboard
 * (Authentication → OAuth Apps) instead.
 *
 *   node scripts/oauth-dev-client.mjs create "My App" http://localhost:5174/auth/protosphere/callback [more redirect URIs…]
 *   node scripts/oauth-dev-client.mjs list
 *   node scripts/oauth-dev-client.mjs delete <client_id>
 *
 * The API URL and service key are read from `supabase status -o env` (run
 * from the repo root, local stack only). A new confidential client's secret
 * is printed once; it is not stored anywhere.
 *
 * Paste the printed client_id into Admin → Integrations → (integration) →
 * "OAuth client id", and tick "Trusted" if the app should sign in without
 * a prompt.
 */
import { execSync } from 'node:child_process'

function localEnv() {
  const out = execSync('supabase status -o env', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })
  const env = {}
  for (const line of out.split(/\r?\n/)) {
    const m = /^([A-Z_]+)="?(.*?)"?$/.exec(line)
    if (m) env[m[1]] = m[2]
  }
  const url = env.API_URL
  const key = env.SERVICE_ROLE_KEY || env.SECRET_KEY
  if (!url || !key) throw new Error('Could not read API_URL / service key from `supabase status`')
  const host = new URL(url).hostname
  if (host !== '127.0.0.1' && host !== 'localhost') throw new Error(`Refusing to run against non-local ${url}`)
  return { url, key }
}

async function call(method, path, body) {
  const { url, key } = localEnv()
  const res = await fetch(`${url}/auth/v1/admin/oauth/clients${path}`, {
    method,
    headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  })
  const text = await res.text()
  if (!res.ok) throw new Error(`${method} ${path || '/'} → ${res.status} ${text}`)
  return text ? JSON.parse(text) : null
}

const [cmd, ...args] = process.argv.slice(2)

if (cmd === 'create') {
  const [name, ...redirectUris] = args
  if (!name || redirectUris.length === 0) {
    console.error('usage: create <name> <redirect_uri> [redirect_uri…]')
    process.exit(2)
  }
  const client = await call('POST', '', { client_name: name, redirect_uris: redirectUris, client_type: 'confidential' })
  console.log(JSON.stringify(client, null, 2))
} else if (cmd === 'list') {
  const data = await call('GET', '')
  const clients = Array.isArray(data) ? data : (data?.clients ?? [])
  for (const c of clients) console.log(`${c.client_id}  ${c.client_name}  ${(c.redirect_uris ?? []).join(' ')}`)
} else if (cmd === 'delete') {
  if (!args[0]) {
    console.error('usage: delete <client_id>')
    process.exit(2)
  }
  await call('DELETE', `/${encodeURIComponent(args[0])}`)
  console.log('deleted', args[0])
} else {
  console.error('usage: oauth-dev-client.mjs create|list|delete …')
  process.exit(2)
}
