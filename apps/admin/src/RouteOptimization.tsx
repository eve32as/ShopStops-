import { useState, type FormEvent } from 'react'
import { gatewayURL, requestJSON } from './transport.ts'

type RouteOptimization = {
  id: string
  routeId: string
  status: string
  errorCode?: string
  baselineDistanceMeters: number
  proposedDistanceMeters?: number
  baselineDurationSeconds: number
  proposedDurationSeconds?: number
  estimatedSavingsCents?: number
  proposedStopIds?: string[]
  approvedBy?: string
}

type RouteOptimizationMetrics = {
  completedOptimizations: number
  projectedDistanceMeters: number
  actualDistanceMeters: number
  projectedDurationSeconds: number
  actualDurationSeconds: number
  estimatedSavingsCents: number
}

function miles(meters: number) {
  return (meters / 1609.344).toFixed(2)
}

function RouteOptimization({ gatewayUrl, sessionToken }: { gatewayUrl: string; sessionToken: string }) {
  const [routeId, setRouteId] = useState('')
  const [requestKey, setRequestKey] = useState('')
  const [job, setJob] = useState<RouteOptimization | null>(null)
  const [metrics, setMetrics] = useState<RouteOptimizationMetrics | null>(null)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')
  const [loading, setLoading] = useState(false)

  function endpoint(path: string) {
    const url = gatewayURL(gatewayUrl, import.meta.env.DEV)
    url.pathname = `${url.pathname.replace(/\/+$/, '')}/${path}`
    return url
  }

  async function requestPreview(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (loading) return
    setError('')
    setMessage('')
    const id = routeId.trim()
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)) {
      setError('Enter a valid route UUID.')
      return
    }
    const key = requestKey || globalThis.crypto?.randomUUID?.() || `route-${Date.now()}`
    setRequestKey(key)
    setLoading(true)
    try {
      const result = await requestJSON<RouteOptimization>(
        endpoint(`dispatch/routes/${encodeURIComponent(id)}/optimizations`),
        sessionToken,
        { method: 'POST', headers: { 'Idempotency-Key': key }, timeoutMs: 10000 },
      )
      setJob(result)
      setRequestKey('')
      setMessage('Optimization queued. Refresh to view the preview when the worker finishes.')
    } catch (requestError) {
      setError(requestError instanceof Error ? requestError.message : 'Could not queue optimization.')
    } finally {
      setLoading(false)
    }
  }

  async function refreshPreview() {
    if (!job || loading) return
    setError('')
    setLoading(true)
    try {
      const result = await requestJSON<RouteOptimization>(
        endpoint(`dispatch/routes/${encodeURIComponent(job.routeId)}/optimizations/${encodeURIComponent(job.id)}`),
        sessionToken,
      )
      setJob(result)
    } catch (requestError) {
      setError(requestError instanceof Error ? requestError.message : 'Could not refresh the preview.')
    } finally {
      setLoading(false)
    }
  }

  async function approvePreview() {
    if (!job || loading) return
    setError('')
    setMessage('')
    setLoading(true)
    try {
      const result = await requestJSON<RouteOptimization>(
        endpoint(`dispatch/routes/${encodeURIComponent(job.routeId)}/optimizations/${encodeURIComponent(job.id)}/approve`),
        sessionToken,
        { method: 'POST' },
      )
      setJob(result)
      setMessage('The approved preview was applied to the unchanged, unassigned route.')
    } catch (requestError) {
      setError(requestError instanceof Error ? requestError.message : 'Could not apply the preview.')
    } finally {
      setLoading(false)
    }
  }

  async function loadMetrics() {
    if (loading) return
    setError('')
    setLoading(true)
    try {
      setMetrics(await requestJSON<RouteOptimizationMetrics>(
        endpoint('dispatch/route-optimization-metrics'), sessionToken,
      ))
    } catch (requestError) {
      setError(requestError instanceof Error ? requestError.message : 'Could not load route metrics.')
    } finally {
      setLoading(false)
    }
  }

  return (
    <section className="panel" aria-label="Asynchronous route optimization">
      <div className="panel-header">
        <div>
          <div className="eyebrow">DISPATCH CONTROL</div>
          <h2>Route optimization preview</h2>
        </div>
        <span className="lock-mark" aria-label="Dispatch or admin only">⌑</span>
      </div>
      <p>Optimization runs asynchronously and only proposes a stop order. Assigned or started routes are never silently reordered; applying a preview checks the original route snapshot.</p>
      <form onSubmit={(event) => void requestPreview(event)}>
        <label>
          Eligible route ID
          <input autoComplete="off" value={routeId} onChange={(event) => { setRouteId(event.target.value); setRequestKey(''); setJob(null) }} required />
        </label>
        <button className="submit-button" disabled={loading} type="submit">
          {loading ? 'Working…' : 'Request preview'}
        </button>
      </form>
      {job ? (
        <article className="notice" aria-label="Optimization preview">
          <h3>Optimization {job.status.replaceAll('_', ' ')}</h3>
          <p>Baseline: {miles(job.baselineDistanceMeters)} mi · {Math.round(job.baselineDurationSeconds / 60)} min</p>
          {job.proposedDistanceMeters !== undefined && job.proposedDurationSeconds !== undefined ? (
            <p>Proposed: {miles(job.proposedDistanceMeters)} mi · {Math.round(job.proposedDurationSeconds / 60)} min · estimated savings {((job.estimatedSavingsCents ?? 0) / 100).toFixed(2)}</p>
          ) : null}
          {job.proposedStopIds ? <p>Proposed stop order: {job.proposedStopIds.join(' → ')}</p> : null}
          {job.errorCode ? <p>Worker result: {job.errorCode}</p> : null}
          {job.approvedBy ? <p>Approved and applied by {job.approvedBy}.</p> : null}
          <button className="refresh-button" disabled={loading} onClick={() => void refreshPreview()} type="button">Refresh preview</button>
          {job.status === 'preview_ready' ? (
            <button className="submit-button" disabled={loading} onClick={() => void approvePreview()} type="button">Approve and apply</button>
          ) : null}
        </article>
      ) : null}
      <div className="panel-footer">
        <button className="refresh-button" disabled={loading} onClick={() => void loadMetrics()} type="button">Load actual route outcomes</button>
        {metrics ? (
          <p role="status">
            Completed: {metrics.completedOptimizations} · distance projected/actual: {miles(metrics.projectedDistanceMeters)} / {miles(metrics.actualDistanceMeters)} mi · duration: {Math.round(metrics.projectedDurationSeconds / 60)} / {Math.round(metrics.actualDurationSeconds / 60)} min · estimated savings: {(metrics.estimatedSavingsCents / 100).toFixed(2)}
          </p>
        ) : null}
      </div>
      {error ? <div className="alert alert-error" role="alert">{error}</div> : null}
      {message ? <div className="alert alert-success" role="status">{message}</div> : null}
    </section>
  )
}

export default RouteOptimization
