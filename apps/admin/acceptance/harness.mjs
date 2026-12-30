import { test as base, expect } from '@playwright/test'
import { gateway, syntheticToken } from './fixtures.mjs'

export { expect }
export const test = base.extend({
  api: async ({ context, baseURL }, provideFixture) => {
    const calls = []
    const unexpected = []
    const handlers = new Map()
    await context.route('**/*', async route => {
      const request = route.request()
      const url = new URL(request.url())
      const target = `${url.origin}${url.pathname}`
      const fixture = handlers.get(`${request.method()} ${target}`)
      if (fixture || (request.method() === 'OPTIONS' && (
        url.origin === new URL(gateway).origin || handlers.has(`GET ${target}`) || handlers.has(`POST ${target}`)
      ))) {
        const headers = { 'access-control-allow-origin': baseURL, 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET, POST, OPTIONS' }
        if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers })
        if (fixture) {
          const { handler, token: syntheticToken } = fixture
          expect(request.headers().authorization).toBe(`Bearer ${syntheticToken}`)
          const call = {
            method: request.method(), origin: url.origin, path: url.pathname, query: url.search,
            body: request.postDataJSON(), key: request.headers()['idempotency-key'],
          }
          calls.push(call)
          return handler({ route, request, call, reply: (json, status = 200) => route.fulfill({ status, headers, json }) })
        }
      } else if (url.origin === baseURL && request.method() === 'GET' &&
        (url.pathname === '/' || url.pathname.startsWith('/assets/') || ['/shopstops-mark.svg', '/favicon.ico'].includes(url.pathname))) {
        return route.continue()
      }
      // All API requests must have an explicit fixture. Never fall through to
      // DNS, a real gateway, payment provider, telemetry or another local port.
      unexpected.push(`${request.method()} ${url.origin}${url.pathname}`)
      return route.abort('blockedbyclient')
    })
    await provideFixture({
      calls,
      get operationCalls() { return calls.filter(call => call.path !== '/v1/admin/overview') },
      on: (method, path, handler, { origin = new URL(gateway).origin, token = syntheticToken } = {}) =>
        handlers.set(`${method} ${origin}/v1${path}`, { handler, token }),
    })
    expect(unexpected, 'All non-static requests must be explicitly simulated').toEqual([])
  },
})

export async function connect(page, api) {
  await page.getByText(/^Operator connection · Setup required$/).click()
  await page.getByRole('textbox', { name: 'Operator connection · public gateway URL' }).fill(gateway)
  await Promise.all([
    page.waitForResponse(response => response.url() === `${gateway}/admin/overview` && response.request().method() === 'GET'),
    page.getByLabel('Operator session token', { exact: true }).fill(syntheticToken),
  ])
  await expect.poll(() => api.calls.filter(call => call.path === '/v1/admin/overview').length).toBe(1)
}

export function navigation(page) {
  return page.getByRole('navigation', { name: 'Admin workspaces', exact: true })
}