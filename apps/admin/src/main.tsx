import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.tsx'
import { ErrorBoundary } from './ErrorBoundary'
import { NetworkNotice } from './NetworkNotice'
import { oidcConfiguration } from './oidcConfig.ts'
import { AdminLogin, callbackPath, type LoginSession } from './oidc.ts'

async function bootstrap() {
  let login: AdminLogin | null = null
  let initialSession: LoginSession | undefined
  let loginError = ''
  const callback = location.pathname === callbackPath
  const responseURL = location.href
  // Remove authorization parameters before any app rendering or API requests.
  if (callback) history.replaceState(null, '', '/')
  try {
    const config = oidcConfiguration(import.meta.env.VITE_OIDC_CONFIG)
    if (config) login = new AdminLogin(config, location.origin, sessionStorage)
    if (callback) {
      if (!login) throw new Error('Login not configured.')
      initialSession = await login.finish(responseURL)
    }
  } catch {
    loginError = callback ? 'Sign-in failed or expired. Start a new sign-in.' : 'Invalid public OIDC configuration. Rebuild with approved provider settings.'
  }
  createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <ErrorBoundary><NetworkNotice /><App login={login} initialSession={initialSession} loginError={loginError} /></ErrorBoundary>
  </StrictMode>,
  )
}
void bootstrap()
