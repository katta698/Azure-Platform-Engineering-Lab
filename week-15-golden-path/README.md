# Week 15 — The golden path

A developer pushes code and gets a running HTTPS endpoint **64 seconds later**,
with no platform engineer involved and **no credential at any of the three
handoffs** where one normally lives.

![Architecture](docs/blog/diagrams/week-15-architecture.svg)

## Cost note

**Measured: $0.0906**, read from Cost Management on 2026-12-06 for the usage
window 25 November to 4 December — **all of it Container Registry**, and
nothing at all from Container Apps or Log Analytics. Predicted before
deployment: under $0.20 for the build day. The registry ran for part of two
days at $0.1666/day, which is the whole bill.

**What runs continuously: nothing.** `scripts/cleanup.sh` destroys the week and
asks Azure for the counts afterwards.

**The shape is the opposite of week 14.** That week's risk was a per-hour meter
bounded only by a clock. This week's is a **per-day registry at $0.1666** that
bills for existing — and the danger is the reverse: roughly $5 a month is small
enough never to be noticed on an invoice.

| | |
| --- | --- |
| ACR Basic | **$0.1666/day**, flat, whether or not an image is pushed or pulled |
| Container Apps, Consumption | **$0.00** here — 180,000 vCPU-seconds and 2M requests free per month, and a revision at zero replicas is not charged at all |
| Log Analytics | capped at 0.5 GB/day in Terraform |
| What teardown must not miss | the registry |

**The expensive mistake available this week costs $72/month.** Three meters sit
at $0.10/hour: `Environment Management Hour`, `Dedicated Plan Management` and
`Environment Private Endpoint`. A Consumption-only environment pays none of
them — but Microsoft's billing page says a private endpoint on the environment
attracts the Dedicated plan management charge **regardless of plan**. Keeping
this environment public is therefore a costed decision, and the reason private
networking is week 16's subject rather than a bolt-on here.

## The claim, and what proves it

Three handoffs normally each carry a credential. None here does:

| Handoff | The usual credential | This week |
| --- | --- | --- |
| GitHub → Azure | a service principal secret in repo secrets | a federated OIDC token, minted per run for this repo and branch |
| GitHub → registry | `docker login` with the ACR admin password | the same token, exchanged by `az acr login` |
| App → registry | registry username and password in the app config | a user-assigned managed identity holding only `AcrPull` |

**The positive:** a push at 14:24:52Z produced new content at 14:25:56Z. The
page names the commit it was built from, so the chain is checkable:

```
$ curl https://ca-orders-wk15-dev-scus-001.<env>.southcentralus.azurecontainerapps.io/
<!doctype html><title>orders</title><h1>orders service</h1><p>build: 317e8ed</p>
<p>deployed by a push, no human in the loop</p>
```

**The control, which matters more:** the registry's admin account does not
exist, so the credential this design refuses to use cannot be used by anyone.

```
$ az acr credential show -n acrwk15devscus001
ERROR: Run 'az acr update -n acrwk15devscus001 --admin-enabled true' to enable admin first.

$ echo "x" | docker login acrwk15devscus001.azurecr.io -u acrwk15devscus001 --password-stdin
unauthorized: authentication required
```

A pipeline that works while the admin account is enabled has demonstrated that
one of two open doors was used. It has not demonstrated anything about
credentials.

## Validated 2026-11-29 — 9 passed / 0 failed

| Test | Result |
| --- | --- |
| Registry on the Basic tier | `Basic`, $0.1666/day |
| Registry admin account disabled | `false` |
| App identity holds AcrPull | `AcrPull` |
| App pulls by identity, no username | identity set, `username: ""` |
| CI app has 0 secrets and a federated credential | secrets=0, federated=1 |
| Repository holds no Actions secrets | 0 |
| **Revision serves an image built by the pipeline** | `orders:317e8ed` |
| **Page names the commit it was built from** | `build: 317e8ed` |
| **Admin credentials cannot be retrieved** | refused |

## What it builds

Twelve resources plus a workflow.

```
terraform/
  main.tf    registry, capped workspace, Consumption environment
  app.tf     the app, its identity, and AcrPull
  cicd.tf    the Entra app registration, its federated credential, AcrPush
app/
  Dockerfile nginx on 8080, serving a page that names its build
.github/workflows/week-15-golden-path.yml
```

**Two identities, deliberately.** The app's may only pull; the pipeline's may
push and change this one app. Collapsing them would let anything that reads the
running app's token publish to the registry.

**`ignore_changes` on the image is what makes the path possible.** Terraform
creates the app pointing at a bootstrap image; the pipeline replaces it on every
deploy. Without that line each `terraform apply` would revert the app and the
two systems would fight over one field forever. Platform owns the shell,
pipeline owns what runs in it.

**The CI role is scoped to the single container app**, not the resource group.
Its job is to change an image, not to create resources beside one.

## Four things that cost time

**GitHub refused the workflow as possibly malicious.** The first version printed
`${{ toJSON(secrets) }}` through a shell command to show the context was empty.
That is the exfiltration shape, the scanner cannot tell a demonstration from the
real thing, and it was wrong on its own terms: had a secret existed, the
expression would have expanded its value onto a command line. Absence is proved
from outside now — `validate.sh` asks GitHub for the secret list.

**`AADSTS700213`, and a pre-check that asked the wrong question.** GitHub sends
an immutable subject claim carrying numeric IDs:

```
repo:katta698@63027619/Azure-Platform-Engineering-Lab@1342954118:ref:refs/heads/main
```

`deploy.sh` had checked whether a *custom* sub claim was configured, found none,
and concluded the documented `repo:owner/name` form applied. The default **is**
the immutable form, so the absence of a customisation proved nothing. It now
**builds** the subject from `gh api users/<owner> .id` and `gh api repos/<repo>
.id`, and refuses to guess if either lookup fails.

**`log_analytics_workspace_id` cannot be set alone.** azurerm 5.x requires
`logs_destination` in the same block. That error also settles why week 08's
workspace could not have been reused: this destination authenticates with the
workspace's shared key, and week 08 disabled local authentication.

**The teardown's first attempt reported Azure empty while an identity was still
live.** `terraform destroy` hit `Directory_ConcurrencyViolation` removing the
federated credential and exited 1. Every Azure count was zero; the Entra app
registration was not. A teardown trusting its exit code, or counting only inside
the resource group, would have called it finished.

## Run it

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # fill in; gitignored
cd .. && bash scripts/deploy.sh                # gate, apply, subject, repo variables
# then push a change under week-15-golden-path/app/
bash scripts/validate.sh                       # 9 checks
bash scripts/cleanup.sh                        # the registry bills per day
```

## What production adds

**A separate repository per app, and an environment per stage.** One federated
credential per repo and branch is the control that makes "any workflow can
deploy" false; a single shared identity across many repos would undo it.

**Image provenance.** Nothing here signs the image or records what went into it.
A real golden path attaches an SBOM and a signature at build, and the deployment
step verifies them — otherwise "the pipeline built it" is an assertion about a
tag, which is mutable.

**A retention policy on the registry.** Untagged manifests accumulate and bill
at $0.10/GB/month beyond the included 10 GiB, and the policy that removes them
is a Premium feature.
