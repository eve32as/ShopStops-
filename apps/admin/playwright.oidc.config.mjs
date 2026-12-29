import { defineConfig } from '@playwright/test'
import configuration from './playwright.config.mjs'

export default defineConfig({
  ...configuration,
  testMatch: '**/oidc.spec.mjs',
  testIgnore: [],
  use: { ...configuration.use, baseURL: 'https://admin.shopstops.test' },
  webServer: {
    ...configuration.webServer,
    command: 'npm run build && npm run preview -- --host 127.0.0.1 --port 4175 --strictPort',
    env: {
      VITE_API_URL: '',
      VITE_OIDC_CONFIG: JSON.stringify({
        issuer: 'https://identity.shopstops.test/', clientId: 'admin-browser', audience: 'shopstops-api',
        scope: 'openid profile', authorizationEndpoint: 'https://identity.shopstops.test/authorize',
        tokenEndpoint: 'https://identity.shopstops.test/token',
      }),
    },
  },
})
