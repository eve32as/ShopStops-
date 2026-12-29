import { gatewayURL } from './transport.ts'

export type OidcConfiguration = {
  issuer: string
  clientId: string
  audience: string
  scope: string
  authorizationEndpoint: string
  tokenEndpoint: string
}

// Only reviewed, public build inputs may choose identity endpoints.
export function oidcConfiguration(raw: string | undefined): OidcConfiguration | null {
  if (!raw?.trim()) return null
  const value: unknown = JSON.parse(raw)
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('Invalid OIDC configuration.')
  const config = value as Record<string, unknown>
  const keys = ['issuer', 'clientId', 'audience', 'scope', 'authorizationEndpoint', 'tokenEndpoint']
  if (Object.keys(config).some(key => !keys.includes(key)) ||
      keys.some(key => typeof config[key] !== 'string' || !config[key] || (config[key] as string).length > 2048)) {
    throw new Error('Invalid OIDC configuration.')
  }
  for (const key of ['issuer', 'authorizationEndpoint', 'tokenEndpoint']) {
    const rawURL = config[key] as string
    const url = gatewayURL(rawURL, false)
    if (url.href !== rawURL || /[\s\\'"<>*;]/.test(rawURL)) throw new Error('Invalid OIDC endpoint.')
  }
  if (!/^[\x21-\x7e]+$/.test(config.clientId as string) || !/^[\x21-\x7e]+$/.test(config.audience as string) ||
      !/^[\x21\x23-\x5b\x5d-\x7e]+(?: [\x21\x23-\x5b\x5d-\x7e]+)*$/.test(config.scope as string) ||
      !(config.scope as string).split(' ').includes('openid') ||
      (config.scope as string).split(' ').includes('offline_access')) {
    throw new Error('Invalid OIDC client, audience or scopes.')
  }
  return config as OidcConfiguration
}

export function oidcConnectOrigins(config: OidcConfiguration | null) {
  // Authorization uses top-level navigation, not a cross-origin fetch.
  return config ? [new URL(config.tokenEndpoint).origin] : []
}

export function adminNginx(template: string, raw: string | undefined) {
  const origins = oidcConnectOrigins(oidcConfiguration(raw))
  return template.replace("connect-src 'self';", `connect-src 'self'${origins.length ? ` ${origins.join(' ')}` : ''};`)
}
