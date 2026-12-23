# Production infrastructure plan — draft for review

**Status: planning only; not approved for deployment.** No Terraform plan or
apply, image publication, DNS change, database migration, or deployment is
authorized by this document. Prices are illustrative, not a quote or spending cap.

## Target and boundaries

- Account: `744135172317`; region: `us-east-1`.
- Domain: `shopsstops.com`; the exact application and API hostnames remain to be
  chosen. The operator reports ownership; independently verify DNS control.
- Operator's planning target: $659/month for **production and staging combined**;
   this is not an enforced cap or approval to provision resources.
- Existing staging resources are in the same account. Do not adopt, modify, or
  reuse their database, Terraform state, networking, DNS records, secrets, or
  routing dataset without a separately reviewed decision. Shared account billing,
  quotas, IAM, and blast radius remain risks even with separate resources.
- The staging prerequisites Terraform root explicitly prohibits production use.
  The current service-runtime root also requires a staging-named OSRM bucket.
  A reviewed production-specific storage/runtime contract and isolated Terraform
  root and state are required; do not bypass validation or apply staging as-is.

## Proposed architecture — subject to design and cost approval

1. Use a separate production VPC across two Availability Zones, with private
   application/database subnets, reviewed egress, and a public HTTPS ALB. The
   illustrative baseline below assumes two NAT gateways and five interface
   endpoint services in two AZs; validate whether both are needed.
2. Use a separate encrypted RDS PostgreSQL database with verified PostGIS support,
   private access, TLS verification, automated backups, deletion protection,
   tested restores, and separate migration/application roles. Multi-AZ failover
   is assumed for the illustrative cost, not yet selected or validated.
3. Use isolated ECS/Fargate services for the API, identity gateway, admin, and
   OSRM. As an initial sizing scenario only, use the existing runtime's two
   API, two gateway and two admin tasks (each 0.5 vCPU/1 GiB), plus one OSRM
   task (2 vCPU/8 GiB). Measure real load and OSRM dataset memory/storage before
   choosing production sizes. A single OSRM task is a single point of failure.
4. Require scanned, approved immutable image digests, a versioned verified routing
   dataset, scoped secrets and roles, private service networking, WAF, monitoring,
   rollback procedures, and an issued certificate for the selected hostname.
   Protect existing parent-domain DNS; its public nameservers currently point to
   `domaincontrol.com`, and existing apex records must not be overwritten without
   owner review. The certificate for the staging hostname does not establish
   coverage for the production hostname.
5. Keep staging and production resource names, datasets, state keys, credentials,
   database, logging, billing tags and access boundaries separate. Decide which,
   if any, shared image repositories are appropriate only after supply-chain and
   access review; existing repository names alone do not prove their suitability.

## Illustrative monthly infrastructure cost

Indicative public on-demand list rates for `us-east-1`, Linux/x86 Fargate and
730 hours/month, checked 2026-12-23. Recheck AWS rates and obtain an actual quote
before approval. This is a **partial baseline**, not a maximum or total bill.

| Item | Assumption | Estimated monthly USD |
| --- | --- | ---: |
| Fargate CPU | 5 vCPU × 730 h × $0.04048 | $147.75 |
| Fargate memory | 14 GiB × 730 h × $0.004445 | $45.43 |
| RDS PostgreSQL | 1 `db.t4g.small` Multi-AZ instance × 730 h × $0.065 | $47.45 |
| RDS gp3 storage | 50 GB × $0.23/GB-month, Multi-AZ rate | $11.50 |
| ALB | 1 × 730 h × $0.0225 | $16.43 |
| ALB capacity | illustrative average 1 LCU × 730 h × $0.008 | $5.84 |
| NAT gateways | 2 × 730 h × $0.045 | $65.70 |
| NAT public IPv4 | 2 × 730 h × $0.005 | $7.30 |
| Interface endpoints | 5 services × 2 AZs × 730 h × $0.01 | $73.00 |
| **Partial subtotal** | | **$420.40** |

The production subtotal leaves $238.60 of the combined $659 target before any
staging charges or other omitted costs. It excludes existing staging charges and
material costs including OSRM
extra Fargate storage, WAF, logs and Container Insights, alarms, Secrets Manager,
KMS, DNS, registry and object storage, backups beyond included allowances,
requests, NAT/endpoint data processing, cross-AZ traffic, internet transfer,
deployment overlap, scaling, taxes, and Stripe fees. RDS burst CPU credits may
cost extra. It does not establish that the $659 target is achievable. Validate
traffic, reliability, retention and storage assumptions before cost approval.

On 2026-12-23, AWS Cost Explorer returned $1.49 in unblended cost for account
`744135172317` for December 1–22 (the end date is exclusive). This is an
account-wide, month-to-date observation, not an isolated staging cost, a full
month's bill, a forecast, or proof that recent resources' costs are complete.
Check reporting lag, credits and billing scope, resource start dates, tags and
the complete bill before using actual spend to forecast the combined budget.

### Existing staging network: list-price scenario

Read-only inspection on 2026-12-23 found two available public NAT gateways with
one address each and five available interface endpoints, each in two subnets,
in a VPC tagged `Environment=staging` and `Project=ShopStops`. Assuming each
remains provisioned continuously for 730 hours and using the rates above:

| Existing staging item | Illustrative monthly USD |
| --- | ---: |
| Two NAT gateways | $65.70 |
| Two public IPv4 addresses | $7.30 |
| Five interface endpoints in two AZs | $73.00 |
| **Staging network partial subtotal** | **$146.00** |

The production partial baseline plus this staging network scenario is **$566.40**,
leaving $92.60 of the $659 planning target before the staging database, other
resources, traffic, and all other exclusions listed above. This is a list-price
scenario, not an actual or forecast bill; verify discounts, credits, billing
coverage and current rates. The Cost Explorer service breakdown showed nearly
zero net amounts for EC2 Other, RDS and VPC during the queried period despite
these resources being present. The reason is unverified; do not reconcile that
observation by assuming free usage, credits, or absence of charges.

One production design alternative is a single NAT gateway instead of two,
reducing the listed NAT and public IPv4 line items by approximately $36.50/month
at these assumptions, before changed cross-AZ traffic and processing charges.
It introduces a shared egress and AZ-failure dependency; assess recovery,
endpoint coverage, cross-AZ traffic and availability requirements before any
decision. Do not remove or alter existing staging infrastructure on this basis.

### Budget alert — configured

On 2026-12-23 the operator authorized an account-scoped monthly AWS cost budget
of $659, `ShopStops-Combined-Monthly-659`, with email notifications above 50%
($329.50) and 80% ($527.20) of actual cost, and above 100% ($659) of forecast
cost. AWS returned the budget and all three notification thresholds. The 50%
notification's email subscriber type was verified; delivery was not tested.
An account budget can also include unrelated workloads. Alerts may be delayed
and **do not stop charges**. Additional alert or budget charges may apply;
verify AWS pricing and the current account allowance.

The baseline also needs explicit estimates for staging RDS and storage, OSRM
additional ephemeral storage, WAF, CloudWatch logs and Container Insights,
CloudMap, secrets and KMS, DNS, registry and object storage, traffic and data
transfer, and deployment overlap. Quantities are unknown; do not treat them as
zero or represent this partial baseline as a completed quote. Establish staging
resource attribution and billing details before selecting a cost or availability
tradeoff. Keep two NAT gateways as the preferred resilience scenario unless an
authorized owner accepts a reviewed alternative.

Rate sources: [Fargate pricing](https://aws.amazon.com/fargate/pricing/),
[ALB pricing](https://aws.amazon.com/elasticloadbalancing/pricing/),
[RDS PostgreSQL pricing](https://aws.amazon.com/rds/postgresql/pricing/),
[VPC pricing](https://aws.amazon.com/vpc/pricing/), and
[PrivateLink pricing](https://aws.amazon.com/privatelink/pricing/).

## Release gates and sequence

1. Verify account ownership, production domain control, budget scope and DNS
   owner; inventory existing resources and quotas. Review a production-specific
   architecture, separate state backend, IAM, security and costed Terraform plan.
2. Complete issuer/audience and trusted-claim provisioning, customer ownership
   and driver assignment reviews, and cross-user negative-path tests. The gateway
   currently **blocks checkout, payments, driver operations and dispatch**; do
   not expose the backend or remove those guards to make deployment appear ready.
3. Confirm image provenance and digests, obtain a production TLS certificate,
   prepare and verify an OSRM dataset, and rehearse a real route and failover.
4. Verify database backups and restore on an isolated copy; rehearse migrations
   using the separate migration role and ledger before any production apply.
5. Complete staged Stripe **test-mode** checkout, webhooks, refunds and
   reconciliation, identity and end-to-end testing, monitoring and rollback
   rehearsals. Priority and extra-pickup test-only protections remain in place.
6. Only after owner review of the real plan, costs and evidence, obtain explicit
   approval for provisioning and a separate approval for live traffic/payments.

See [production launch status](production-launch-status.md),
[production readiness](production-readiness.md), and
[identity gateway](identity-gateway.md) for the existing safeguards and limits.
