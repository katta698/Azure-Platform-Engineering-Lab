# Week 17 — Change a setting, not a deployment

An application reads its settings from outside itself. A value changes in the
portal and the running app serves the new one — same revision, same container,
nothing rebuilt. The one setting that is a password never enters the config
store at all.

![Architecture](docs/blog/diagrams/week-17-architecture.svg)

## Cost note

**This week is as close to free as the lab gets, and the only thing that bills
is the registry.** App Configuration has a free tier big enough for a lab, Key
Vault charges per operation, and Container Apps stays inside its monthly grant.
A container registry bills for existing.

Rates read from the retail price API on 2026-12-12, southcentralus:

| | |
| --- | --- |
| App Configuration **Free** | **$0.00 / day** |
| App Configuration Developer | $0.12 / day |
| App Configuration Standard | $1.20 / day — about $36/month, the accident to avoid |
| App Configuration Premium | $9.60 / day |
| Container Registry Basic | $0.1666 / day |
| Key Vault operations | $0.03 per 10,000 |
| Container Apps consumption | $0.00 inside the monthly grant |

**Measured: $0.0848**, read from Cost Management on 2026-12-21 against **under
$0.05 predicted** in `meters.json` before anything was created. The prediction
was low, and the reason is worth keeping: it assumed one day of registry
charges and the build straddled two calendar days.

| Meter | 2026-12-12 | 2026-12-13 | Total |
| --- | --- | --- | --- |
| Container Registry — Basic Registry Unit | $0.0526 | $0.0318 | **$0.0844** |
| Container Registry — Task vCPU Duration | $0.0000 | $0.0000 | $0.0000 |
| Key Vault — Operations | $0.0002 | $0.0002 | $0.0004 |
| App Configuration — Free Instance | $0.0000 | $0.0000 | $0.0000 |
| | | | **$0.0848** |

**Container Apps produced no billed line at all.** Not a zero row — no row.
The consumption grant absorbed it, and `az acr build` likewise cost $0.0000
against the Task vCPU Duration meter.

**Read the bill after the usage days have CLOSED, not one day after teardown.**
Week 16 published $3.0880, read the day after its teardown, and the final
figure was $7.0652 — a second day of charges posted afterwards. A day is not
enough; wait until the calendar days the deployment spanned are both behind
you.

**What runs continuously: nothing.** The week was destroyed on 2026-12-13 —
18 resources — and the console was photographed reporting the resource group
gone and no soft-deleted vault holding the name.

**The expensive accident here is a tier, not a mistake.** Standard is $1.20/day
and it bills because the store exists, not because anything reads it. Nothing
about a half-empty config store looks expensive.

**The free tier's limit is a quota, not a price.** 1,000 requests per day, then
HTTP 429 until midnight UTC. An app polling a sentinel key every 30 seconds
from one replica spends 2,880 requests a day and would exhaust it before lunch.
The refresh strategy and the tier are one decision, not two — this app reads
per request behind a 10-second cache.

## The claim, and what proves it

**The claim.** A configuration change reaches a running application in seconds,
on the same revision, with nothing redeployed. A secret referenced from the
config store is never held by it.

Neither half is proved by a successful `terraform apply`. Both need a control:

| | |
| --- | --- |
| the change reached the app | the revision name is **character-for-character identical** before and after |
| the secret lives in the vault | removing the app's `Key Vault Secrets User` role makes **only the secret line** fail |

## Measured 2026-12-12

| Test | Expected | Actual |
| --- | --- | --- |
| Portal edit reaches the running app | seconds | **24 seconds** |
| Revision after the change | unchanged | `ca-orders-wk17-dev-scus-001--0000003`, identical |
| Feature flag reaches the app | one poll | banner appeared within one poll |
| Role removal breaks the secret read | only the secret | **21 seconds**, secret line `REFUSED`, everything else serving |
| Teardown | nothing left | 18 destroyed, resource group gone, no soft-deleted vault |

The refusal figure is the one that matters. An app that reads a secret
successfully has not shown where the secret lives; an app that keeps rendering
everything except the secret has.

## What it builds

19 resources declared in `rg-config-wk17-dev-scus-001`, 18 destroyed. The
nineteenth is the app's `Key Vault Secrets User` assignment, removed during
the week to prove where the secret lives, and so already gone at teardown.

| | |
| --- | --- |
| `azurerm_app_configuration` | the store, **Free tier**, `local_auth_enabled = false` |
| `azurerm_key_vault` | `rbac_authorization_enabled = true`, holding one generated password |
| `azurerm_app_configuration_key` ×4 | a title, two labelled titles (`dev`, `prod`), and a **Key Vault reference** |
| `azurerm_app_configuration_feature` | the banner flag |
| `azurerm_user_assigned_identity` | the app's identity, outliving the app |
| `azurerm_role_assignment` ×5 | three read roles for the app, two data-plane roles for the deployer |
| `azurerm_container_registry` | Basic, the only thing that bills |
| `azurerm_container_app_environment`, `azurerm_container_app` | where the app runs |

**`local_auth_enabled = false` changes who Terraform is.** With access keys
off, the store has no connection string, so the provider writes key-values as
the signed-in Entra identity — and without `App Configuration Data Owner` the
apply fails on the first key, *after* creating the store successfully.
`deploy.sh` reads the deployer's object ID from `az ad signed-in-user show` for
exactly this. Key Vault behaves the same way with RBAC authorization on.

**The Key Vault reference is a content type, not a feature.** The key-value's
value is a URI and its content type is
`application/vnd.microsoft.appconfig.keyvaultref+json`. The store holds a
location; resolving it is a second call, made by the app with its own identity.

**The bootstrap image cannot be the week's image.** A container app cannot be
created around an image nobody has pushed, and the image cannot be pushed to a
registry the plan has not created. The app starts on a public MCR image and
`ignore_changes` leaves the real tag alone afterwards.

## Run it

```bash
cd week-17-config-without-redeploy
cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # then fill it in
./scripts/deploy.sh          # registers providers, then applies
./scripts/build_and_push.sh  # az acr build, no local Docker
./scripts/cleanup.sh         # destroys, then asks Azure what is left
```

`deploy.sh` registers the providers rather than Terraform doing it: provider
registration is subscription-wide shared state, and one week's destroy must not
unregister a provider another week still needs.

State ran **local** for this week because HCP Terraform was unavailable on
build day. The `cloud {}` block is in `versions.tf` and the week's state has
not been migrated; see the pending item in the lab's session notes.

## What production adds

- **Not the Free tier.** No SLA, no Private Link, no soft delete, and a 1,000
  request/day quota. Developer at $0.12/day is the honest floor for anything
  real; Standard adds geo-replication and thirty days of history.
- **A customer-managed key** on the store and the vault, rather than
  Microsoft-managed.
- **Private endpoints** on both, so the config read never leaves the network.
- **A push model for refresh.** This app polls behind a short cache, which is
  the right shape for a lab and the wrong shape for a store under quota. Event
  Grid can tell the app a key changed instead.
- **Soft delete left on.** The azurerm provider purges a soft-deleted vault on
  destroy by default, which is what a lab wants and the opposite of what a
  production tenant wants.
