import { gatewayURL } from './transport.ts'

export function adminConfiguration(raw: string | undefined, development: boolean, origin?: string) {
  // The runtime ALB serves admin and /v1 on the same origin. Development keeps
  // manual entry; a configured URL always takes precedence and is validated.
  if (!raw?.trim()) {
    if (!development && origin) {
      try { return { baseUrl: gatewayURL(`${origin}/v1`, false).href.replace(/\/+$/, ''), error: '' } }
      catch { /* Local previews retain manual entry, never an insecure default. */ }
    }
    return { baseUrl: '', error: '' }
  }
  try { return { baseUrl: gatewayURL(raw, development).href.replace(/\/+$/, ''), error: '' } }
  catch { return { baseUrl: '', error: 'Invalid VITE_API_URL. Configure an approved public HTTPS gateway without credentials, query or fragment and rebuild.' } }
}