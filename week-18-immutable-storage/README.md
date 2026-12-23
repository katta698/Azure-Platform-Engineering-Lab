# Week 18 — Storage that survives an auditor

A blob is written, then locked. After that the subscription Owner cannot delete
it, cannot overwrite it, and cannot shorten the period it is held for.

**Locking does not change what the policy does. It changes whether you can
take the policy away.** That is not what this week set out to prove -- the
control was built expecting an unlocked container to allow the delete, and it
does not. Measured 2026-12-23.

## Cost note

**The storage price is not the risk in this week.** Hot block blob, LRS, South
Central US is **$0.0184 per GB per month** for the first 50 TB, read from the
retail price API on 2026-12-22. This lab stores kilobytes. The storage line
rounds to zero.

Three things are the risk, and none of them is the price per gigabyte.

**Two meters bill for a blob account EXISTING.** Neither is a disk and neither
is exotic:

| Meter | Product | Price |
| --- | --- | --- |
| `Account Enabled` | General Block Blob v2, **Turbo LRS** | **$20.00 / month** |
| `Public Endpoint Standard Hour Enabled` | **Blob Features** | **$0.084 / hour**, about $61/month |
| `Private Endpoint Premium Hour Enabled` | Blob Features | $0.60 / hour, about $438/month |

They are unreachable here — `account_tier` is pinned to Standard, and nothing
opts into a Blob Features entitlement — and every one of them is written down
in `meters.json` with the mechanism that makes it unreachable. The lab learned
this in week 11, where a $6 flat Grafana meter was never surfaced because only
one meter of four had been looked at.

**Tier minimums outlast the data.** Archive has a 180-day minimum, cold 90,
cool 30. Move a blob to archive and delete it the next day and you pay 180 days
anyway. A lifecycle rule can therefore cost more than leaving the data alone.

**The teardown has a tail, and that is the week working.** A locked policy
cannot be deleted, so the container cannot, so the storage account cannot, so
the resource group cannot. `retention_days` defaults to **1**, which is Azure's
minimum, so the tail is one day. `cleanup.sh` destroys what it can, names what
it cannot, and is run again the next day.

**Measured:** not yet -- read after the usage days close, which is not before 2026-12-25.

## The claim, and what proves it

**The claim.** Once the policy is locked, the subscription Owner cannot delete
the data until the retention expires.

A successful apply proves none of it. Measured 2026-12-23, 9 tests, 0 failures:

| Test | Result |
| --- | --- |
| Delete the protected blob as Owner | **refused**, and the error names immutability |
| Shorten the retention from 1 day to 0 | **refused** -- a locked policy extends, never shrinks |
| Delete the blob in the UNLOCKED container | **refused too** |
| Remove the unlocked POLICY, then delete | **both succeed** -- the escape an unlocked policy leaves |
| Remove the locked POLICY | **refused** -- this is what locking buys |
| Delete under a legal hold | **refused**, with no expiry date anywhere |

**The third row is the correction.** The control originally assumed an
unlocked container would allow the delete. It does not: both locked and
unlocked policies protect against deletes and overwrites, which Microsoft's
own documentation says and which the figure notes for slot 04 already
recorded. The difference locking makes is to the POLICY, not to the data --
an unlocked policy can be deleted, and once it is gone so is the protection.

So the honest control is row four against row five: remove the policy and the
data becomes deletable; lock it and you cannot remove it.

## What it builds

| | |
| --- | --- |
| `azurerm_storage_account` | StorageV2, LRS, **blob versioning on**, **shared access keys off** |
| `azurerm_storage_container` ×3 | `locked`, `unlocked`, `hold` |
| `azurerm_storage_blob` ×3 | one identical blob in each, so the control is a control |
| `azurerm_storage_container_immutability_policy` ×2 | one day, **created unlocked** |
| `azurerm_storage_management_policy` | hot → cool → archive on age |
| `azurerm_role_assignment` | Storage Blob Data Contributor for the deployer |

**Terraform does not lock the policy, deliberately.** Locking is the only
irreversible act in the week, so a reader performs it in the portal and
photographs the warning first. It would also make the first `terraform destroy`
impossible without anyone having chosen that.

**Terraform cannot set a legal hold at all.** There is no azurerm resource;
`azurerm_storage_container` exposes `has_legal_hold` as read-only. It is set
from the CLI or the portal, which makes it the one part of this week that
cannot be codified.

**Shared access keys are off, so the deployer needs a data-plane role.**
Subscription Owner is control-plane and does not carry blob write. The apply
creates the account and the containers successfully, then fails on the first
blob. `deploy.sh` reads the object ID from `az ad signed-in-user show` and
grants `Storage Blob Data Contributor` at account scope.

## Run it

```bash
cd week-18-immutable-storage
cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # then fill it in
./scripts/deploy.sh      # creates everything, locks nothing
# then, in the portal: photograph the unlocked policy, photograph the lock
# warning, and lock the policy on the 'locked' container only
./scripts/validate.sh    # the three proofs, plus the legal hold
./scripts/cleanup.sh     # run once now, once after the retention expires
```

## What production adds

- **A retention period from the regulation**, not from convenience. One day is
  Azure's minimum and this lab's teardown budget. SEC 17a-4 is years.
- **Version-level immutability** rather than container-level, so a policy can
  follow an individual blob version.
- **A legal hold process.** The hold itself is one CLI call; knowing who may
  set one, and who may clear it, is the hard part.
- **Private endpoints**, so the account is not reachable from the internet at
  all — and a Blob Features charge of $0.60/hour to go with it.
- **Test unlocked first, always.** An unlocked policy refuses deletes and
  overwrites exactly like a locked one. The only thing locking adds is that
  you can never take it back.
