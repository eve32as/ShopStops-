import { test as base, expect } from '@playwright/test'
import { gateway, overview, replacementGateway, replacementToken, syntheticToken } from './fixtures.mjs'

export { expect }
export const test = base.extend({
  api: async ({ context, baseURL }, provideFixture) => {
    const calls = []
    const backgroundCalls = []
    const unexpected = []
    const handlers = new Map()
    await context.route('**/*', async route => {
      const request = route.request()
      const url = new URL(request.url())
      const isGateway = url.origin === new URL(gateway).origin
      const isOverview = url.pathname === '/v1/admin/overview'
      const isReplacementOverview = url.origin === new URL(replacementGateway).origin && isOverview
      if (isGateway || isReplacementOverview) {
        const headers = { 'access-control-allow-origin': baseURL, 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET, POST, OPTIONS' }
        if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers })
        const key = `${request.method()} ${url.pathname}`
        const handler = isGateway && handlers.get(key)
        if (handler) {
          expect(request.headers().authorization).toBe(`Bearer ${syntheticToken}`)
          const call = {
            method: request.method(), path: url.pathname, query: url.search,
            body: request.postDataJSON(), key: request.headers()['idempotency-key'],
          }
          calls.push(call)
          return handler({ route, request, call, reply: (json, status = 200) => route.fulfill({ status, headers, json }) })
        }
        if (isOverview && request.method() === 'GET') {
          const authorization = request.headers().authorization
          const tokens = isReplacementOverview ? [syntheticToken] : [syntheticToken, replacementToken]
          expect(tokens.map(token => ['Bearer', token].join(' '))).toContain(authorization)
          backgroundCalls.push({ origin: url.origin, authorization })
          return route.fulfill({ status: 200, headers, json: overview })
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
    await provideFixture({ calls, backgroundCalls, on: (method, path, handler) => handlers.set(`${method} /v1${path}`, handler) })
    expect(unexpected, 'All non-static requests must be explicitly simulated').toEqual([])
  },
})

export async function connect(page) {
  await page.getByText(/^Operator connection · Setup required$/).click()
  await page.getByRole('textbox', { name: 'Operator connection · public gateway URL' }).fill(gateway)
  await Promise.all([
    page.waitForResponse(response => response.url() === `${gateway}/admin/overview` && response.request().method() === 'GET'),
    page.getByLabel('Admin session token', { exact: true }).fill(syntheticToken),
  ])
}

export function navigation(page) {
  return page.getByRole('navigation', { name: 'Admin workspaces', exact: true })
}