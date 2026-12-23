# Staging migration image: binary vulnerability scan — 2026-12-23

**Do not run this artifact pending remediation or reviewed disposition.**
No migration executable, ECS migration task or database migration was run by this
assessment. A binary-symbol finding is not proof of exploitability in the actual
migration flow, and absence of other findings is not a comprehensive security
assessment.

## Artifact and method

- Account/region: `744135172317`, `us-east-1`; repository `shopstops-migrate`.
- Image digest: `sha256:2180acd83a45d5b2037307d6151d1c96eb0c7915302423a7a0b6c98f60c335ec`.
- Source: `f2b0aff085763e455000be230762b0d5306ceec7`; publisher
  [run 51306420459, attempt 2](https://github.com/eve32as/ShopStops-/actions/runs/51306420459).
- ECR scan failed with `UnsupportedImageError` for OS/package manager. Its
  absent severity counts do not constitute a clean result.
- Pulled the exact manifest/layers using ECR read access, checked their digests,
  and extracted only the migration ELF executable into an isolated temporary
  directory without executing it or starting a container.
- Ran `govulncheck` **v1.11.0** in binary mode. Scanner host Go: **go1.27.4**;
  vulnerability database: `https://vuln.go.dev`, reported updated
  **2026-12-16 21:59:06 UTC**. The host version does not replace the Go version
  embedded in the scanned executable.

## Reported known-vulnerability matches

| Advisory | Component found in artifact | Scanner-reported fixed version |
| --- | --- | --- |
| [GO-2026-7052](https://pkg.go.dev/vuln/GO-2026-7052) | Go standard library `go1.26.11` | `go1.26.12` |
| [GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051) | Go standard library `go1.26.11` | `go1.26.12` |
| [GO-2026-7049](https://pkg.go.dev/vuln/GO-2026-7049) | Go standard library `go1.26.11` | `go1.26.12` |
| [GO-2026-7039](https://pkg.go.dev/vuln/GO-2026-7039) | Go standard library `go1.26.11` | `go1.26.12` |
| [GO-2026-7037](https://pkg.go.dev/vuln/GO-2026-7037) | Go standard library `go1.26.11` | `go1.26.12` |
| [GO-2026-6629](https://pkg.go.dev/vuln/GO-2026-6629) | `golang.org/x/text v0.29.0` | `v0.41.0` |
| [GO-2026-5970](https://pkg.go.dev/vuln/GO-2026-5970) | `golang.org/x/text v0.29.0` | `v0.39.0` |

## Required follow-up

Review current supported Go builder patches and dependency upgrades, align
compiler versions across CI and image builds, and resolve approved immutable
builder digests. Verify compatibility rather than merely changing version strings.
Run the relevant regression and SQL integration tests, rebuild a new immutable
staging image, and rescan its actual executable. Retain the old digest as an
identified unapproved artifact; do not silently replace it or declare it safe
because its ECR scan could not run. Binary scanning does not assess CA-bundle
freshness, migration SQL, IAM, secrets, backup/restore or runtime configuration.
