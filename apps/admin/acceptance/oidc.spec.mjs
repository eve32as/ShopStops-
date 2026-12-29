import { test, expect } from '@playwright/test'

const issuer = 'https://identity.shopstops.test/'
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')
const appOrigin = 'https://admin.shopstops.test'

test.beforeEach(async ({ page }) => {
  // Synthetic HTTPS origin, backed only by the local packaged static preview.
  await page.route(`${appOrigin}/**`, async route => {
    const url = new URL(route.request().url())
    if (url.pathname.startsWith('/v1/')) return route.abort()
    const response = await page.request.get(`http://127.0.0.1:4175${url.pathname}${url.search}`)
    return route.fulfill({ response })
  })
})

async function signIn(page, options = {}) {
  let authorization
  let exchanged = 0
  await page.route(`${issuer}**`, async route => {
    const url = new URL(route.request().url())
    if (url.pathname === '/authorize') {
      authorization = url
      expect(url.searchParams.get('code_challenge_method')).toBe('S256')
      expect(url.searchParams.get('nonce')).toBeTruthy()
      return route.fulfill({ contentType: 'text/html', body: '<p>Synthetic identity provider</p>' })
    }
    expect(url.pathname).toBe('/token')
    exchanged++
    const body = new URLSearchParams(route.request().postData())
    const verifier = body.get('code_verifier')
    expect(verifier).toBeTruthy()
    const { createHash } = await import('node:crypto')
    expect(createHash('sha256').update(verifier).digest('base64url')).toBe(authorization.searchParams.get('code_challenge'))
    return route.fulfill({
      json: {
        token_type: 'Bearer', access_token: 'synthetic-api-access', expires_in: options.expires ?? 60,
        refresh_token: 'must-not-persist',
        id_token: `${encode({ alg: 'RS256' })}.${encode({
          iss: issuer, aud: 'admin-browser', sub: 'operator',
          exp: Math.floor(Date.now() / 1000) + 60, iat: Math.floor(Date.now() / 1000),
          nonce: options.badNonce ? 'wrong' : authorization.searchParams.get('nonce'),
        })}.synthetic-signature`,
      },
    })
  })
  await page.goto('/#overview')
  await page.getByText(/^Operator connection · Setup required$/).click()
  await page.getByRole('button', { name: 'Sign in with identity provider', exact: true }).click()
  await expect(page).toHaveURL(/identity\.shopstops\.test\/authorize/)
  const callback = new URL(authorization.searchParams.get('redirect_uri'))
  callback.searchParams.set('state', options.badState ? 'wrong' : authorization.searchParams.get('state'))
  callback.searchParams.set('code', 'synthetic-code')
  await page.goto(callback.href)
  return { callback: callback.href, exchanged: () => exchanged }
}

test('PKCE sign-in uses memory-only access token, cleans callback, pins API and clears session on logout', async ({ page }) => {
  let requests = 0
  await page.route('**/v1/admin/overview', route => {
    requests++
    expect(new URL(route.request().url()).origin).toBe(appOrigin)
    expect(route.request().headers().authorization).toBe(['Bearer', 'synthetic-api-access'].join(' '))
    return route.fulfill({ json: {
      kind: 'overview', generatedAt: new Date().toISOString(), checkouts: { pending: 17 },
      refunds: { pending: 0, succeeded: 0, failed: 0, canceled: 0 },
      manualCosts: { recordCount: 0, totalCents: '0' },
      shopperTasks: { assigned: 0, verifiedCompleted: 0, pendingReviewEarnings: 0 },
    } })
  })
  const { callback } = await signIn(page)
  await expect(page).toHaveURL(`${appOrigin}/`)
  await expect(page.getByRole('heading', { name: '17 records', exact: true })).toBeVisible()
  expect(requests).toBe(1)
  await page.getByText(/^Operator connection · Session entered/).click()
  await expect(page.getByLabel('Operator connection · public gateway URL', { exact: true })).toBeDisabled()
  await expect(page.getByLabel('Admin session token', { exact: true })).toHaveValue('')
  const storage = await page.evaluate(() => JSON.stringify([Object.entries(sessionStorage), Object.entries(localStorage)]))
  expect(storage).not.toContain('synthetic-api-access')
  expect(storage).not.toContain('must-not-persist')
  await page.getByRole('button', { name: 'Sign out / clear session' }).click()
  await expect(page.getByRole('heading', { name: '17 records', exact: true })).toHaveCount(0)
  await page.goto(callback)
  await page.getByText(/^Operator connection · Setup required$/).click()
  await expect(page.getByRole('alert')).toContainText('Sign-in failed or expired')
  expect(requests).toBe(1)
})

for (const options of [{ badState: true }, { badNonce: true }]) {
  test(`callback fails closed for ${options.badState ? 'state' : 'nonce'} mismatch`, async ({ page }) => {
    let apiCalls = 0
    await page.route('**/v1/**', route => { apiCalls++; return route.abort() })
    const result = await signIn(page, options)
    await expect(page).toHaveURL(`${appOrigin}/`)
    await page.getByText(/^Operator connection · Setup required$/).click()
    await expect(page.getByRole('alert')).toContainText('Sign-in failed or expired')
    expect(apiCalls).toBe(0)
    expect(result.exchanged()).toBe(options.badState ? 0 : 1)
  })
}

test('expiry clears private records and cancels pending overview responses', async ({ page }) => {
  let finish
  await page.route('**/v1/admin/overview', route => new Promise(resolve => {
    finish = async () => { await route.fulfill({ json: { checkouts: { pending: 99 } } }).catch(() => {}); resolve() }
  }))
  await signIn(page, { expires: 1 })
  await expect(page.getByText(/^Operator connection · Setup required$/)).toBeVisible()
  await page.getByText(/^Operator connection · Setup required$/).click()
  await expect(page.getByRole('alert')).toContainText('Your session expired')
  if (finish) await finish()
  await expect(page.getByRole('heading', { name: '99 records', exact: true })).toHaveCount(0)
})

test('401 clears OIDC session without retrying or showing provider details', async ({ page }) => {
  let requests = 0
  await page.route('**/v1/admin/overview', route => {
    requests++
    return route.fulfill({ status: 401, json: { error: 'private-provider-detail' } })
  })
  await signIn(page)
  await expect(page.getByText(/^Operator connection · Setup required$/)).toBeVisible()
  await page.getByText(/^Operator connection · Setup required$/).click()
  await expect(page.getByRole('alert')).toContainText('Your session was rejected')
  expect(requests).toBe(1)
  await expect(page.locator('body')).not.toContainText('private-provider-detail')
})

test('403 keeps the identity but exposes no data and grants no privileges; reload loses the token', async ({ page }) => {
  let requests = 0
  await page.route('**/v1/admin/overview', route => {
    requests++
    return route.fulfill({ status: 403, json: { error: 'private-provider-detail' } })
  })
  await signIn(page)
  await expect(page.getByText(/^Operator connection · Session entered/)).toBeVisible()
  await expect(page.getByRole('alert')).toContainText('Access denied')
  expect(requests).toBe(1)
  await expect(page.locator('body')).not.toContainText('private-provider-detail')
  await page.reload()
  await expect(page.getByText(/^Operator connection · Setup required$/)).toBeVisible()
  expect(requests).toBe(1)
})
