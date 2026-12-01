> **CANCELLED 1 Dec 2026 by the user ("leave the cleanup"). Nothing in this plan was done. Kept only as a record.**

# INT2 clean-up plan: one version 01.00.0000 per integration (draft, 1 Dec 2026)

The user asked: "cleanup everything and make new integrations as v1.0.0 only". This plan replaces, for these four integrations only, the earlier rule of making a new version and never editing.

**Nothing below has been done yet.** Deleting, deactivating and activating all wait for the user's yes in the build session.

## Scope
| Integration (project) | Today | Base for the final 01.00.0000 |
|---|---|---|
| Landing `NS2NVAR_ItemReceipt_Orchestrator` (NS2ADW) | 0000 Configured, **0001 Active** (L2, C11, C16) | 0001 |
| Prep `NS_Prepare_ADW_for_NVAR_ItemReceipt` (NS2ADW) | 0000 and 0001 Configured and broken (NS2LOOP), **0002 Active** (C17) | 0002 |
| Send orchestrator `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` (ADW2NVAR, must stay **Public**) | **0000 Active**, 0001 Configured (O1, O2) | 0001 if Q1 = yes, else 0000 |
| Send worker `ADW_Send_for_NVAR_ItemReceipt_Worker` (ADW2NVAR) | **0000 Active**, 0001 Configured (W1, W2, W4) | 0001 if Q1 = yes, else 0000 |

Also to delete:
- project **`ZZ_TO_DELETE_MS_DEV_NS90_ADW2NVAR`**: the C0 mistake. It holds a copy of INT1's orchestrator, two early clones, and project-level copies of `ADW_APP_CONN`, `NARVAR_RMA_REST`, `REST_TRIGGER` and `JOB_AUDIT_LOOKUP`;
- the C2 copy **`ADW_Send_for_NS_Return_Authorization_Orchestrator` 1.0.0** in ADW2NVAR.

**Not touched:**
- INT1: the NVAR2ADW and ADW2NS projects, including the source orchestrator in ADW2NS;
- COMMON and everything shared: connections, lookups, the NS2MS flows;
- `TEST_NVAR_Return_Approval_POST`, its connection `NARVAR_APPROVAL_TEST`, and ADW2NVAR's own connections and lookups.

## How each final 01.00.0000 is made (same identifier, so no caller needs re-wiring)
The callers find each other by identifier and major version:
- landing → prep: Local Integration 1.0;
- prep → orchestrator: code `ADW_SEND_FOR_NVAR_ITEMR_ORCHE`, version `01.00.0000`, which resolves to 1.x;
- orchestrator → worker: 1.0.

So each integration keeps its identifier. The steps for each one:
1. Re-extract the base version read-only (flow plus every map) and confirm its ADW bindings in View mode. This is the rollback record (see Rollback).
2. If 01.00.0000 is active, deactivate it. Then **delete every version except the base**.
3. From the base, **Create new version** and type **01.00.0000**.
4. Change nothing, then compare the new version's extract with the base's (it must be identical).
5. Activate 01.00.0000 with **Production** tracing. The orchestrator must keep **Public** scope.
6. Delete the base version.
7. Verify through the API: one version only, ACTIVATED, not locked. Re-check every ADW binding in View mode.

**Open risk, probed on the first integration (the worker):** OIC may refuse a new version number lower than the one it is created from. If it does, I stop and ask. The fallback is to keep the latest version number as it is (for example landing 1.0.1) and only delete the rest, or to use a new identifier, which means re-wiring the callers.

## Order (callees first; nothing is scheduled, the landing schedule stays CANCELLED)
1. Worker
2. Orchestrator
3. Prep
4. Landing
5. The C2 copy in ADW2NVAR
6. Project ZZ_TO_DELETE

Between steps, check that no INT2 instance is running. While a step is in progress, its integration is briefly inactive. Nothing calls it, because the landing does not run.

## Rollback
- An integration or archive export (IAR or CAR) is **blocked** in this OIC instance: export returns 404 "restricted to feature oic.console.export_intg_from_project", as seen on 30 Nov. So the rollback is the read-only extract (flow plus every map XSLT) taken in step 1, kept in `INT2\docs\rollback\` together with the build log.
- Deleted versions cannot be restored, only rebuilt by hand from those extracts. **Tell me if you want a CAR export done by an admin first.**

## What ends up active
landing 01.00.0000, prep 01.00.0000, orchestrator 01.00.0000 (Public), worker 01.00.0000. All use Production tracing and have no schedule.

## Questions for the user
1. **Q1:** should the send fixes in 01.00.0001 (worker W1, W2, W4; orchestrator O1, O2) become the new 1.0.0? They are verified but have never run.
2. **Q2:** landing lg2 `LogRequestPayload` stores the NetSuite token on every run. Remove it in the new landing 1.0.0, or keep it as it is?
3. **Q3 (D3):** should the worker read the store's `.NVAR` row (as INT1 does) instead of `.NVAR_POST`? Either way, the rows go in COMMON, which gaurav.bajpai has locked.
4. Go ahead with the deletions listed above?
