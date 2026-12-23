# Week 16 — One connection string, two regions

An application writes to a database through a name that is not a server. The
database fails over to another region, and the application keeps writing —
without a connection string, a config change or a restart.

![Architecture](docs/blog/diagrams/week-16-architecture.svg)

## Cost note

**This is the most expensive week in the lab so far, and the reason is
structural.** A failover group needs a second compute replica in a second
region, and Azure SQL bills compute **per replica**. There is no cheaper
arrangement of this week; there is only a shorter one.

Rates read from the retail price API on 2026-12-06:

| | |
| --- | --- |
| Hyperscale provisioned Gen5, southcentralus | **$0.219192 / vCore / hour** |
| Hyperscale provisioned Gen5, centralus | **$0.219192 / vCore / hour** |
| The pair, at the 2-vCore Hyperscale minimum | **$0.876768 / hour** — about $640/month |
| Storage | $0.12 and $0.10 per GB/month, billed on actual allocation from a 10 GB floor |
| Backup | LRS at $0.096/GB/month, chosen over the RA-GRS default at $0.24 |

**Measured: $7.0652**, read 2026-12-23 after every usage day had closed,
against **$2.41 predicted** before anything was created.

| Resource group | Cost |
| --- | --- |
| `rg-sql-guardrail-probe-scus` | **$3.5310** |
| `rg-sql-wk16-dev-scus-001` (primary) | $1.7683 |
| `rg-sql-wk16-dev-cus-001` (secondary) | $1.7659 |
| | **$7.0652** |

**CORRECTED 2026-12-23. This README and the published post both said
$3.0880.** That figure was read one day after teardown, before a second day of
charges posted. Two things change with the real number:

- **Half the week was the guardrail probe**, not the failover group. Proving
  the guardrail across three request shapes cost more than the pair of
  replicas it was protecting, and the original cost note did not mention it.
- **The two replicas came out even**, $1.7683 against $1.7659. The earlier
  reading showed the secondary billing more and recorded it as unexplained
  hour-boundary rounding. That explanation is withdrawn: there was nothing to
  explain, only a bill read too early.

**Read the bill after every calendar day the deployment touched has closed.**

**What runs continuously: nothing.** `scripts/cleanup.sh` destroys the week and
then asks Azure, **in both regions**, what is left.

**Serverless is not the cheaper option here.** Serverless Hyperscale Gen5 is
$0.702 per vCore-hour against $0.219192 provisioned. It pays off on an idle
database; this week drives a continuous write loop, so it would bill the higher
rate for the whole window.

**The expensive mistake available this week is a default.** Hyperscale defaults
to **one** high-availability replica, and a Hyperscale geo-secondary
*inherits* its primary's high-availability setting — so leaving the default in
place buys four compute replicas for a week that needs two. `ha_replicas = 0`
is deliberate, and it is the wrong choice in production, where that replica is
what makes a local failover fast.

**The teardown risk is a region, not a resource.** The geo-secondary lives in
`rg-sql-wk16-dev-cus-001`, in a region nothing else in this lab uses. Every
teardown check written here so far counted the week's own region and would have
reported a clean teardown over a replica billing $0.438/hour.

**The paired region was refused.** Microsoft's guidance is to put the secondary
in the primary's pair, which for South Central US is North Central US. Creating
a logical server there fails with `ProvisioningDisabled — Provisioning is
restricted in this region`, and the capability API agrees: Hyperscale reads
`Visible` there against `Available` in South Central US, Central US, West US 3
and West Central US. *Visible* means the tier exists in the region and this
subscription may not provision it. Central US is the fallback, and it costs
more — the pair would have been $0.803704/hour with North Central US.

## The claim, and what proves it

| | |
| --- | --- |
| The application names | `fog-orders-wk16-dev-scus-001.database.windows.net` |
| which is | a DNS CNAME with a 30-second TTL, pointing at whichever server holds the primary role |
| so a failover changes | the DNS record, not the application |

Proving it needs **two** figures, not one. A database serving traffic in Central
US proves only that a database exists in Central US. What proves
the week is the listener string being byte-identical before and after while the
*Primary* label moves region.

## Validated 2026-12-07 — 18 passed / 1 failed

| Test | Result |
| --- | --- |
| Entra-only authentication on both servers | `true`, both |
| A password login is refused | refused |
| Service tier / vCores | `Hyperscale`, `2` |
| High-availability replicas | `0` — the geo-secondary inherits this |
| Backup storage redundancy | `Local` |
| Failover policy | `Manual` (the portal's *Customer managed*) |
| Roles | South Central US `Primary`, Central US `Secondary` |
| Listener CNAME names the primary region | `cr12.southcentralus1-a.control...` |
| Firewall | one rule, and no *allow all Azure services* |
| **4 vCores refused by the guardrail** | **NOT DENIED at the time** — see below |
| 2 vCores allowed through the same policy | `orders` |

**The guardrail failure was real, and chasing it found a better bug.** The
policy could not be applied while the week was live. Applied afterwards against
a throwaway logical server (a server with no database has no compute charge),
it still let `az sql db create --capacity 4` straight through — while refusing
the identical request sent as raw ARM.

The reason is the request body:

```
az rest PUT  {"sku":{"name":"HS_Gen5","family":"Gen5","capacity":4}}   DENIED
az sql db create --capacity 4  ->  {"sku":{"name":"HS_Gen5_4"}}        ALLOWED
```

**The CLI never sends `sku.capacity`.** It sends the composite name and ARM
expands it into name plus capacity *after* policy has evaluated the request, so
a rule written against `sku.capacity` has nothing to read. Terraform's azurerm
provider sends the same composite form — which means this guardrail would not
have stopped an 8-vCore database created by the very tool this lab deploys
with.

This is week 14's lesson inverted. There the allowlist used the composite name
while ARM *stores* the split form. Here the rule used the split form while
clients *send* the composite one. **A guardrail has to match the shape of the
request, and for Azure SQL there are two of them.**

The policy now tests both, and all three cases are measured:

| Request | Result |
| --- | --- |
| `az sql db create --capacity 4` → `HS_Gen5_4` | **denied** |
| raw ARM `sku.capacity: 4` | **denied** |
| `az sql db create --capacity 2` → `HS_Gen5_2` | **created** |

One more Azure constraint found on the way: adding a parameter to an existing
policy definition fails with `InvalidPolicyParameterUpdate` unless the new
parameter carries a `defaultValue`.

## The failover, measured twice

| | Fail over | Fail back |
| --- | --- | --- |
| Writes attempted / committed | 763 / 728 | 565 / 532 |
| **Window of failed writes** | **11.2s** | **12.9s** |
| Committed rows lost | **0** | **0** |
| Accepted by | both servers in one run | both servers in one run |

A planned failover synchronises before it switches, which is why nothing was
lost. The errors inside the window read `Failed to update database "orders"
because the database is read-only` — the client still reaching the old primary,
which is exactly what the listener's 30-second DNS TTL buys you.

## What it builds

```
terraform/
  main.tf       two resource groups, two logical servers, the database, the group
  variables.tf  the four choices that move the bill
  outputs.tf    the listener, and both resource groups
scripts/
  deploy.sh     price gate, provider registration, apply
  validate.sh   Azure's answers, including the guardrail as a PAIR
  failover.sh   write loop first, then the failover, then what the client saw
  write_loop.py writes to the listener with an Entra token and reconciles rows
  cleanup.sh    destroy, then count what is left in BOTH regions
```

**No SQL login exists on either server.** `administrator_login` is omitted and
`azuread_authentication_only` is true, so there is no password to rotate and
none for a promoted secondary to inherit. Authentication is a property of the
**server**, so it is configured identically on both — a geo-secondary that
authenticates differently is a gap a drill finds and an outage does not.

**Only the primary's database is declared.** The failover group creates the
geo-secondary itself, at the same tier and size. That is also why the cost
doubles rather than being a decision taken twice.

**Customer-managed failover policy**, which Terraform spells `Manual`.
Microsoft-managed failover fires for *every* group in a region at once, cannot
be triggered for a single group, and waits a grace period of at least an hour —
unusable as a drill and unusable as a targeted recovery.

## A guardrail, and a deny proven with a PAIR

`terraform/guardrails` gains a policy denying any SQL database above 2 vCores.
It matches on **`sku.capacity`**, not on a SKU name, and that is week 14's
lesson spent once: there the allowlist held `GP_Standard_D2ds_v5` — the
composite form Terraform accepts — while ARM stores the name and tier
separately, so the list matched nothing and the policy denied every PostgreSQL
server, including the week's own. ARM splits a SQL SKU the same way:
`HS_Gen5_2` arrives as name `HS_Gen5`, family `Gen5`, capacity `2`.

`validate.sh` tests both halves: a 4-vCore create must be refused, **and** this
week's 2-vCore database must exist under the same policy. A deny only ever
tested with a refusal is indistinguishable from one that denies everything.

## Run it

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # tenant and subscription; gitignored
cd .. && bash scripts/deploy.sh                # price gate, then apply
bash scripts/validate.sh
bash scripts/failover.sh 180                   # write loop, failover, what the client saw
bash scripts/cleanup.sh                        # both regions, counted
```

## What production adds

**Zone redundancy, and a high-availability replica.** This week protects
against a region; it does nothing about an availability zone or a single node.
Zone redundancy is a separate meter at $0.730 per vCore-hour and the HA replica
is another full compute charge — both omitted here deliberately and both named
rather than quietly skipped.

**A private data tier.** The servers here are reachable on the public endpoint
with a firewall rule naming one address. Azure's own *Allow Azure services*
rule is not used: it admits every tenant's resources, not just this
subscription's. A failover group behind private endpoints needs private DNS
resolving a listener CNAME in whichever region is currently primary, which is
its own week.

**An application that retries.** The write loop here reconnects on failure
because a pooled connection holds the old primary's address. Production needs
that as a retry policy with backoff, not as a loop.
