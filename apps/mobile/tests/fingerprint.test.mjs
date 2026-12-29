import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
import test from 'node:test'

const require = createRequire(import.meta.url)
const expoRequire = createRequire(require.resolve('expo/package.json'))
const { createFingerprintAsync } = expoRequire('@expo/fingerprint')
const projectRoot = fileURLToPath(new URL('..', import.meta.url))

test('Expo fingerprint honors ignored asset globs', async () => {
  const options = { platforms: ['android'], silent: true }
  const included = await createFingerprintAsync(projectRoot, options)
  const ignored = await createFingerprintAsync(projectRoot, { ...options, ignorePaths: ['assets/**'] })
  const icon = fingerprint => fingerprint.sources.find(source => source.filePath === 'assets/icon.png')

  assert.ok(icon(included)?.hash)
  assert.equal(icon(ignored)?.hash, null)
})
