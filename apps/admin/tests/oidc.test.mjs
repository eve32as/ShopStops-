import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import { InMemoryWebStorage } from 'oidc-client-ts'
import { oidcConfiguration, oidcConnectOrigins, adminNginx } from '../src/oidcConfig.ts'
import { AdminLogin, callbackURL, validatedSession } from '../src/oidc.ts'

const config = {
  issuer: 'https://identity.shopstops.test/', clientId: 'admin-browser', audience: 'shopstops-api',
  scope: 'openid profile', authorizationEndpoint: 'https://identity.shopstops.test/authorize',
  tokenEndpoint: 'https://tokens.shopstops.test/token',
}
const origin = 'https://admin.shopstops.test'
function tokens(nonce, overrides = {}) {
  const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')
  return {
    access_token: 'synthetic-api-token', token_type: 'Bearer', expires_in: 60,
    id_token: `${encode({ alg: 'RS256' })}.${encode({
      sub: 'operator', iss: config.issuer, aud: config.clientId, nonce,
      exp: Math.floor(Date.now() / 1000) + 60, iat: Math.floor(Date.now() / 1000), ...overrides,
    })}.synthetic-signature`,
    refresh_token: 'never-persist-this',
  }
}

test('OIDC and CSP fail closed for unknown keys, unsafe endpoints and offline scope', () => {
  assert.equal(oidcConfiguration(''), null)
  assert.deepEqual(oidcConfiguration(JSON.stringify(config)), config)
  for (const value of [
    {}, { ...config, clientSecret: 'not-allowed' }, { ...config, scope: 'profile' },
    { ...config, scope: 'openid offline_access' }, { ...config, clientId: 'bad\nid' },
    ...['http://idp.shopstops.test/token', 'https://127.0.0.1/token', 'https://*.shopstops.test/token',
      'https://idp.shopstops.test/token?secret=x', '******idp.shopstops.test/token',
      'https://idp.shopstops.test/token; connect-src *', 'https://idp.shopstops.test/\\token',
    ].map(tokenEndpoint => ({ ...config, tokenEndpoint })),
  ]) assert.throws(() => oidcConfiguration(JSON.stringify(value)))
  const template = readFileSync(new URL('../../../docker/admin/nginx.conf', import.meta.url), 'utf8')
  assert.equal(adminNginx(template, ''), template)
  assert.deepEqual(oidcConnectOrigins(config), ['https://tokens.shopstops.test'])
  assert.ok(adminNginx(template, JSON.stringify(config)).includes("connect-src 'self' https://tokens.shopstops.test;"))
  assert.ok(adminNginx(template, JSON.stringify(config)).includes("frame-ancestors 'none'"))
  assert.throws(() => adminNginx(template, '{"issuer":"https:*"}'))
})

test('redirect is fixed to the app origin; API token must differ from a valid ID token', () => {
  assert.equal(callbackURL(origin), `${origin}/oidc/callback`)
  for (const value of ['http://admin.shopstops.test', `${origin}/other`, '******admin.shopstops.test', 'https://admin.shopstops.test?x=1']) {
    assert.throws(() => callbackURL(value))
  }
  const response = tokens('nonce')
  assert.equal(validatedSession(response, config).token, response.access_token)
  for (const invalid of [
    { ...response, expires_in: 0 }, { ...response, expires_in: Infinity },
    { ...response, token_type: 'Basic' }, { ...response, access_token: response.id_token },
    tokens('nonce', { iss: 'https://untrusted.test/' }), tokens('nonce', { aud: 'other-api' }),
    tokens('nonce', { exp: 1 }), tokens('nonce', { iat: Date.now() / 1000 + 600 }),
    tokens('nonce', { aud: [config.clientId, 'other'], azp: 'other' }),
  ]) assert.throws(() => validatedSession(invalid, config))
})

test('PKCE callback validates state/nonce, consumes state once and never stores tokens', async t => {
  const savedWindow = globalThis.window
  const savedFetch = globalThis.fetch
  t.after(() => { globalThis.window = savedWindow; globalThis.fetch = savedFetch })
  let request
  let exchanges = 0
  const store = new InMemoryWebStorage()
  globalThis.window = { location: { assign: url => { request = new URL(url) } } }
  const login = new AdminLogin(config, origin, store)
  globalThis.fetch = async (url, options) => {
    exchanges++
    assert.equal(url, config.tokenEndpoint)
    assert.equal(options.credentials, 'omit')
    const body = new URLSearchParams(options.body)
    assert.equal(body.get('grant_type'), 'authorization_code')
    assert.ok(body.get('code_verifier'))
    assert.equal(body.get('redirect_uri'), callbackURL(origin))
    return new Response(JSON.stringify(tokens(request.searchParams.get('nonce'))), { headers: { 'Content-Type': 'application/json' } })
  }
  await login.start()
  assert.equal(request.searchParams.get('response_type'), 'code')
  assert.equal(request.searchParams.get('code_challenge_method'), 'S256')
  assert.ok(request.searchParams.get('nonce'))
  assert.ok(request.searchParams.get('code_challenge'))
  const callback = `${callbackURL(origin)}?code=synthetic&state=${request.searchParams.get('state')}`
  assert.equal((await login.finish(callback)).token, 'synthetic-api-token')
  assert.equal(store.length, 0)
  await assert.rejects(login.finish(callback))
  assert.equal(exchanges, 1)
  await login.start()
  const badState = `${callbackURL(origin)}?code=synthetic&state=wrong`
  await assert.rejects(login.finish(badState))
  assert.equal(exchanges, 1)
  await login.start()
  globalThis.fetch = async () => new Response(JSON.stringify(tokens('wrong-nonce')), { headers: { 'Content-Type': 'application/json' } })
  await assert.rejects(login.finish(`${callbackURL(origin)}?code=synthetic&state=${request.searchParams.get('state')}`))
  assert.equal(store.length, 0)
})

test('logout invalidates in-flight login and callback; stale and denied callbacks fail closed', async t => {
  const savedWindow = globalThis.window
  const savedFetch = globalThis.fetch
  t.after(() => { globalThis.window = savedWindow; globalThis.fetch = savedFetch })
  let request
  const store = new InMemoryWebStorage()
  globalThis.window = { location: { assign: url => { request = new URL(url) } } }
  const login = new AdminLogin(config, origin, store)
  const starting = login.start()
  login.clear()
  await assert.rejects(starting)
  assert.equal(request, undefined)
  await login.start()
  let release
  let fetched
  const fetchStarted = new Promise(resolve => { fetched = resolve })
  globalThis.fetch = () => { fetched(); return new Promise(resolve => { release = resolve }) }
  const finishing = login.finish(`${callbackURL(origin)}?code=synthetic&state=${request.searchParams.get('state')}`)
  await fetchStarted
  login.clear()
  release(new Response(JSON.stringify(tokens(request.searchParams.get('nonce'))), { headers: { 'Content-Type': 'application/json' } }))
  await assert.rejects(finishing)
  assert.equal(store.length, 0)
  await login.start()
  const key = store.key(0)
  const state = JSON.parse(store.getItem(key))
  store.setItem(key, JSON.stringify({ ...state, created: 1 }))
  await assert.rejects(login.finish(`${callbackURL(origin)}?code=synthetic&state=${request.searchParams.get('state')}`))
  await login.start()
  await assert.rejects(login.finish(`${callbackURL(origin)}?error=access_denied&state=${request.searchParams.get('state')}`))
  assert.equal(store.length, 0)
  for (const url of [`${origin}/other?code=x&state=y`, `${callbackURL(origin)}?code=x&state=y&state=z`,
    `${callbackURL(origin)}?code=x&error=denied&state=y`, `${callbackURL(origin)}?code=x&state=y#token=x`]) {
    await assert.rejects(login.finish(url))
  }
})
