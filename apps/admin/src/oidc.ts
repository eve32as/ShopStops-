import { OidcClient, WebStorageStateStore } from 'oidc-client-ts'
import type { OidcConfiguration } from './oidcConfig.ts'

export type LoginSession = { token: string; expiresAt: number }
const statePrefix = 'shopstops.oidc.'
export const callbackPath = '/oidc/callback'

export function callbackURL(origin: string) {
  const url = new URL(origin)
  if (url.origin !== origin || (url.protocol !== 'https:' &&
      !(url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)))) {
    throw new Error('Sign-in requires HTTPS.')
  }
  return `${origin}${callbackPath}`
}

export function validatedSession(response: {
  access_token: string; token_type: string; expires_in?: number; id_token?: string
}, config: OidcConfiguration, now = Date.now()): LoginSession {
  if (!response.access_token || /[\s]/.test(response.access_token) ||
      response.token_type.toLowerCase() !== 'bearer' ||
      !Number.isFinite(response.expires_in) || response.expires_in! <= 0 || response.expires_in! > 86400 ||
      !response.id_token || response.access_token === response.id_token) throw new Error('Invalid login response.')
  // Code-flow tokens arrive directly from the configured HTTPS token endpoint.
  // The gateway independently verifies the API token's signature and privileges.
  const parts = response.id_token.split('.')
  if (parts.length !== 3) throw new Error('Invalid ID token.')
  const claims = JSON.parse(atob(parts[1].replace(/-/g, '+').replace(/_/g, '/')))
  const audience = Array.isArray(claims.aud) ? claims.aud : [claims.aud]
  if (claims.iss !== config.issuer || !audience.includes(config.clientId) ||
      (audience.length > 1 && claims.azp !== config.clientId) ||
      (claims.azp !== undefined && claims.azp !== config.clientId) ||
      typeof claims.sub !== 'string' || !claims.sub ||
      !Number.isFinite(claims.exp) || claims.exp * 1000 <= now ||
      !Number.isFinite(claims.iat) || claims.iat * 1000 > now + 60000) throw new Error('Invalid ID token claims.')
  return { token: response.access_token, expiresAt: Math.min(now + response.expires_in! * 1000, claims.exp * 1000) }
}

export class AdminLogin {
  private client: OidcClient
  private storage: Storage
  private config: OidcConfiguration
  private generation = 0
  constructor(config: OidcConfiguration, origin: string, storage: Storage) {
    this.config = config
    this.storage = storage
    this.client = new OidcClient({
      authority: config.issuer, client_id: config.clientId, redirect_uri: callbackURL(origin),
      response_type: 'code', response_mode: 'query', scope: config.scope,
      metadata: { issuer: config.issuer, authorization_endpoint: config.authorizationEndpoint, token_endpoint: config.tokenEndpoint },
      stateStore: new WebStorageStateStore({ store: storage, prefix: statePrefix }),
      loadUserInfo: false, disablePKCE: false, fetchRequestCredentials: 'omit',
      requestTimeoutInSeconds: 15, staleStateAgeInSeconds: 300,
      extraQueryParams: { audience: config.audience }, resource: config.audience,
    })
  }
  clear() {
    this.generation++
    for (let index = this.storage.length - 1; index >= 0; index--) {
      const key = this.storage.key(index)
      if (key?.startsWith(statePrefix)) this.storage.removeItem(key)
    }
  }
  async start() {
    this.clear()
    const generation = this.generation
    const request = await this.client.createSigninRequest({ nonce: crypto.randomUUID() })
    if (generation !== this.generation) { this.clear(); throw new Error('Login cancelled.') }
    window.location.assign(request.url)
  }
  async finish(url: string) {
    const callback = new URL(url)
    if (callback.origin + callback.pathname !== this.client.settings.redirect_uri || callback.hash ||
        callback.searchParams.getAll('state').length !== 1 ||
        !callback.searchParams.get('state') ||
        callback.searchParams.getAll('code').length + callback.searchParams.getAll('error').length !== 1 ||
        callback.searchParams.getAll('iss').length > 1 ||
        (callback.searchParams.has('iss') && callback.searchParams.get('iss') !== this.config.issuer)) {
      this.clear(); throw new Error('Invalid login callback.')
    }
    const generation = this.generation
    try {
      const { state } = await this.client.readSigninResponseState(url)
      if (!state.nonce || !state.code_verifier || Date.now() / 1000 - state.created > 300) throw new Error('Login transaction expired.')
      const response = await this.client.processSigninResponse(url)
      if (generation !== this.generation) throw new Error('Login cancelled.')
      return validatedSession(response, this.config)
    } finally { this.clear() }
  }
}
