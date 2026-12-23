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

## Remediation candidates — not published replacements

The follow-up source change upgrades all three Go image builders and CI to
`go1.26.12`, and pins the official `golang:1.26.12-bookworm` image index to
`sha256:d82c8c8dab5c865232fec0667bc1d1e7796800739ec1cac0c9ba88dd744adeb0`.
The digest was resolved from official Docker Hub tag metadata and independently
checked against the registry manifest, including Linux/amd64 support, on
2026-12-23. This is not a comprehensive vulnerability assessment of that builder.

`golang.org/x/text` was upgraded to `v0.41.0`; its module requirements also
upgraded indirect `golang.org/x/sync` to `v0.22.0`. Expanding binary checks to the
gateway additionally flagged GO-2026-6813, GO-2026-6812, GO-2026-6811 and
GO-2026-6810 in `github.com/go-jose/go-jose/v4 v4.1.4`. The established library
was upgraded to `v4.1.6` without changing application verification policy or
cryptographic algorithms.

All repository Go tests, vet and module verification passed locally using the
exact `go1.26.12` compiler. Static Linux/amd64 API, gateway and migration candidate
executables were built from the changed source with the Dockerfiles' Go build
flags. `govulncheck v1.11.0` in binary mode reported **no vulnerabilities found**
for each candidate using the same database timestamp above. These local
candidates were not executed and are not the previously published artifact.

CI now builds all five images and scans the actual API, gateway and migration
executables copied from unstarted containers, failing if the pinned scanner
reports findings or cannot complete. Image-build and extracted-image scan results
must be verified in hosted CI. An approved new immutable image must subsequently
be published and its actual binary rescanned before use. The original published
digest at the top of this report remains blocked; no candidate result clears it.
This Go-specific gate does not scan the admin or OSRM image contents; those
images and their operating-system or non-Go dependencies need separate assessment.

## Published patched staging artifact — 2026-12-23

PR #12 merged as `68d0bb0d75e309813c25307c80f1eb41431354a2`; its
[main CI run](https://github.com/eve32as/ShopStops-/actions/runs/51315306001)
passed all nine jobs. The operator approved staging publication; the
[publisher run](https://github.com/eve32as/ShopStops-/actions/runs/51316374499)
succeeded from that merge commit. ECR read-back identified:

`744135172317.dkr.ecr.us-east-1.amazonaws.com/shopstops-migrate@sha256:8d65d5af94a8facc44a6771f5e08510166151f89ca8b3584e2f1fdc24e81b76c`

The associated tag is `release-68d0bb0d75e309813c25307c80f1eb41431354a2-20261223110428`.
The exact ECR manifest and layer digests were verified; the migration ELF was
extracted without execution and scanned with `govulncheck v1.11.0`, whose
database reported updated 2026-12-16 21:59:06 UTC. The binary scan reported
**no vulnerabilities found**. This is a time-bound Go binary result, not a
complete image, CA-bundle, supply-chain, database, or runtime assessment.

ECR's own scan again returned `FAILED`, `UnsupportedImageError` for OS/package
manager; it is not a clean ECR scan. The previous `2180acd...` digest remains
blocked. No image was executed, no ECS migration task started, and no database
migration or application deployment ran. Provenance, backup/restore and other
release gates remain required before any proposed staging execution.
