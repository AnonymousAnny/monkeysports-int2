# INT2 release 1.0: plan (1 Dec 2026, awaiting the user's yes in the build session)

The user asked, in the parent session: "Yes, release 1.0"; "delete the older 1.0 versions and create new version from 1.0.1 and make them as 1.0 so the initial code commit goes as 1.0"; and, for leftovers, "delete them as necessary". This replaces the new-version rule for these four integrations. Read-only facts were checked through the API on 1 Dec, 16:0x UTC.

## 1. Backup: export is blocked, so the rollback is read-only extracts
- An integration archive returns **404** ("restricted to feature oic.console.export_intg_from_project"). A project archive returns **500**, even with `archiveName`. So no CAR or IAR can be made from this account. Ask an OIC admin if a real CAR is wanted first.
- **Instead,** before any change, I'll take a read-only extract (flow plus every map's XSLT) of **every version that will be deleted**, and of the base versions. They go into `E:\MonkeySports\INT2\docs\rollback\` (durable, not the scratchpad), with SHA-256 fingerprints. The View-mode bindings are recorded with them.
- **Deleted versions cannot be restored from these extracts; they can only be rebuilt by hand.**

## 2. One version 01.00.0000 per integration (same identifier, so callers need no re-wiring)
Order: callees first, so each caller always has an active target. **Worker → orchestrator → prep → landing.**

| Integration | Base (latest tested) | Versions deleted |
|---|---|---|
| Worker `ADW_SEND_FOR_NVAR_ITEMR_WORKE` (ADW2NVAR) | 01.00.0001 (active; E2E passed) | 01.00.0000 (deactivated); then 01.00.0001 once the new 0000 is active |
| Orchestrator `ADW_SEND_FOR_NVAR_ITEMR_ORCHE` (ADW2NVAR, **Public**) | 01.00.0001 (active; E2E passed) | 01.00.0000; then 01.00.0001 |
| Prep `NS_PREPA_ADW_FOR_NVAR_ITEMR` (NS2ADW) | 01.00.0002 (active; T2 passed) | 01.00.0000 and 01.00.0001 (both still NS2LOOP-broken); then 01.00.0002 |
| Landing `NS2NVAR_ITEMRECEIP_ORCHESTRAT` (NS2ADW) | 01.00.0001 (active; T1/T2 passed) | 01.00.0000; then 01.00.0001 |

Steps for each integration:
1. Read-only extract of every version (section 1).
2. **Delete the old versions** other than the base. All are Configured (inactive), so no deactivation is needed.
3. From the base, open **Create new version** and type **01.00.0000**.
   - **Unknown:** OIC may refuse a number lower than the base's. This is probed on the first integration, the worker. If it refuses, **I stop and ask**.
   - Fallback (a): keep each latest number as the single version (e.g. worker 1.0.1).
   - Fallback (b): a new identifier, which means re-wiring every caller.
4. Compare: the new 0000's extract must equal the base's. Re-check every ADW binding in View mode.
5. **Activate 01.00.0000 with Audit tracing.** That deactivates the base.
   - The orchestrator must be **Public**: a new version came out Private once before (C14), so I'll check it and switch it on.
   - Landing: confirm the **schedule stays CANCELLED**.
6. **Delete the base version.** Verify through the API: one version, 01.00.0000, ACTIVATED, Audit, not locked.

Links kept or re-established:
- **prep InvokeBatches → orchestrator:** design-time pointer 1.0. Its m5 pins version `'01.00.0000'`, which will exist and be active again, so **open item 15 closes**.
- **landing i6 → prep 1.0;** **orchestrator → worker 1.0;** all ADW bindings (TransformData → NS2NVAR, GetEligibleCount, GetLandRecordCount, AssignWorkers, the worker's five ADW steps). All are re-checked in View mode.
- **Worker:** PostReturnApproval on **NARVAR_APPROVAL_REST**, ACCESS_TOKEN from the **.NVAR** row, and the th1 and a16 texts. They carry over unchanged in the new version; re-checked afterwards.

**What is briefly inactive:** between step 5 of one integration and step 3 of the next, nothing calls these flows. The landing schedule is off, and no run is made.

## 3. Leftovers to delete (exact identifiers, checked 1 Dec)
- **Project `ZZ_TO_DELETE_MS_DEV_NS90_ADW2NVAR`** (identifier `MS_DEV_NS90_ADW2NVAR`, with underscores):
  - copies of the worker, orchestrator and `ADW_SEND_FOR_NS_RETU_AUTH_ORCH` (all 01.00.0000, Configured);
  - its project-level references to `NARVAR_RMA_REST`, `ADW_APP_CONN` and `REST_TRIGGER`;
  - lookups `JOB_AUDIT_LOOKUP` and `NS_BATCH_OPTIONS_LOOKUP`.

  Deleting the project removes only these project copies, not COMMON's connections or lookups. I'll confirm each connection is an override of the shared one before deleting.
- **In ADW2NVAR:**
  - `ADW_SEND_FOR_NS_RETU_AUTH_ORCH` 01.00.0000: the C2 copy of INT1's orchestrator. INT1's original in ADW2NS is not touched.
  - `TEST_NVAR_RETURN_APPROV_POST` 01.00.0000 (active, Audit/Debug: deactivate, then delete; there is no 01.00.0001).
  - Then connection **`NARVAR_APPROVAL_TEST`**.
- **In NS2ADW:** `NS_EXTRA_TO_LAND_ADW_ITEMR` 01.00.0000 (`NS_Extract_to_Land_ADW_ItemReceiptLine`).
  - **It is locked by your account since 13 Nov.** I'd unlock it, then delete it.
  - It is unused: the dependent row points to `NS_EXTR_TO_LAND_ADW_TRAN_LINE`.
  - There is **no** separate `NS_Extract_to_Land_ADW_ItemReceipt` in NS2ADW.

**Never touched:** INT1's NVAR2ADW and ADW2NS (including their originals), COMMON, `Temp_RMA`, the NS2MS and InRiver flows, `NARVAR_RMA_REST` (in COMMON and in ADW2NVAR), and the shared land flows `NS_EXTRAC_TO_LAND_ADW_TRANSACT` and `NS_EXTR_TO_LAND_ADW_TRAN_LINE`.

## 4. Verification and log
- API: each of the four has one version, 01.00.0000, ACTIVATED, Audit, not locked; the orchestrator is Public; the landing schedule is CANCELLED.
- The leftovers return 404.
- Every binding is re-checked in View mode.
- Everything is logged in `OIC_BUILD_LOG.md`. Then I stop and message the parent session (ADW table drop and landing-run question next). **No integration is run.**

## Decision for the user
- Go ahead as planned, **including** unlocking and deleting the locked `NS_EXTRA_TO_LAND_ADW_ITEMR`?
- Or go ahead **but skip** that locked clone?
