# L2 fix: `NS2NVAR_ItemReceipt_Orchestrator`, dependent-row reset and line wait

**Where this comes from:** an independent trace of the exported OIC projects (MonkeySports, Stussy and one other NS2ADW project), the INT2 run logs and ADW, with a second agent challenging the proposed fix. The verdict was *sound with changes*; the changes are already folded in below.

## The problem: two defects, both copied from the Stussy template

| # | Defect | Evidence | Effect |
|---|---|---|---|
| 1 | **No reset.** The orchestrator never puts the line-landing row in `NS90_GN_STAGING.GN_LOOKUP_DEPENDENT_INTEGRATIONS` (ItemReceipt → ItemReceiptLine) back to `Ready`. | The NS2MS SalesOrder, CustomerDeposit and CustomerRefund orchestrators each run `UpdateStatusReady` (pure SQL on `ADW_APP_CONN`) as the first step of every page loop, right before `InvokeToLand`. INT2's orchestrator has no such step. In ADW (30 Nov) the ItemReceipt row is `Success` while the SalesOrder row is `Ready`. | After the first run, the line landing never picks the row up again, so headers land without lines. |
| 2 | **The line wait is switched off.** In label `l6`, assignment `a37` sets `hasAllDependentIntegrationProcessed = 'true'` (SalesOrder: `'false'`). The `WhileNotProcessed` poll therefore runs 0 times, and there is no first wait. | Seen in the export and in the run-1 flow log (`a37` = 'true'; `wh1` doesn't iterate). | The orchestrator never waits for the lines and never sees a line-landing failure. Once prep is re-enabled (L3), prep can run on missing or partial lines. |

No database-side mechanism exists: no procedure, trigger or scheduler job touches that table (checked in ADW). The reset has to be in OIC.

## The fix

**Don't edit the existing integration.** Create a **new version** of `NS2NVAR_ItemReceipt_Orchestrator` (01.00.0000 → **01.00.0001**) in project `MS_DEV-NS90_NS2ADW` and make every change below there. Leave 01.00.0000 untouched as the fallback. Keeping the same major version means callers and the schedule follow the new version once it's activated, and activating it is your call. Copy the steps from `NS2MS_SalesOrder_Orchestrator`, which has them.

1. **Reset.** Make these the first actions inside the page loop `WhileExitLoopIsFalse` (wh0), **before** `InvokeToLand`: a map plus an ADW invoke `UpdateStatusReady` on `ADW_APP_CONN` ("Run a SQL Statement").
   ```sql
   UPDATE NS90_GN_STAGING.GN_LOOKUP_DEPENDENT_INTEGRATIONS
   SET    STATUS = #NEW_STATUS, ERROR_MSG = NULL
   WHERE  DRIVER_DATA_DOMAIN = #DRIVER_DATA_DOMAIN AND SRC_SYSTEM_ID = #SRC_SYSTEM_ID AND TGT_SYSTEM_ID = #TGT_SYSTEM_ID
   AND    IS_ACTIVE = 'true' AND (INTEGRATION_CODE IS NOT NULL OR INTEGRATION_CODE != '')
   ```
   - Map `NEW_STATUS` = `"Ready"` (exact case), `DRIVER_DATA_DOMAIN` = `$dataDomain`, `SRC_SYSTEM_ID` = `$currentSourceSystemId`, `TGT_SYSTEM_ID` = `$currentTargetSystemId`.
   - SalesOrder's version doesn't clear `ERROR_MSG`. Clearing it here avoids a stale error blocking the next pickup.
2. **Switch the poll on.** In `l6`, change `a37` from `'true'` to `'false'`.
3. **First wait**, as in SalesOrder:
   - In the assignments, add `dependentFirstProcessingWait` = `dvm:lookupValue($dataDomainConfigLookupName, 'KEY', fn:concat($currentTargetSystemId, "|DEPENDENT_FIRST_PROCESSING_WAIT"), 'VALUE', '15')`.
   - Add a Wait `WaitForDependentProcessing` = `$dependentFirstProcessingWait` as the first action inside `WhileNotProcessed` (wh1).
   - Add the lookup row `monkey-sports-sbx.ADW|DEPENDENT_FIRST_PROCESSING_WAIT` = `15` to `ITEM_RECEIPT_CONFIG_LOOKUP`, and check that `|DEPENDENT_STATUS_CHECK_INTERVAL_WAIT` = `2` exists.
4. **Poll cap.** This is needed before the 15-minute schedule goes on, because otherwise a stuck line landing blocks every later run for up to about 24 hours.
   - In `l6`, set `dependentPollCount` = `0`.
   - In the poll router's *otherwise* route, before the interval wait, set `dependentPollCount` = `number($dependentPollCount) + 1`.
   - Add a route after the `F` route: `number($dependentPollCount) >= 40` (about 11 minutes). It sets `exitLoop` = `'true'`, the processed flag = `'true'` and `jobStatus` = `'Failed'`, and logs a line. The next run's reset recovers the row.
5. **Keep** INT2's watermark route as it is: it only advances when `jobStatus = 'Success'`, which is correct.
6. **When re-enabling prep (L3):** call prep only when `jobStatus = 'Success'`.

No new ADW objects are needed. To roll back, reactivate 01.00.0000.

## Tests

The fixed override window re-lands the same 6 test receipts (IR IDs 29804, 30306, 31753, 31854, 31855, 34607), which gives 6 headers and 14 lines. Keep the schedule off while testing.

**P0, before the first run** (expect exactly 1 row, status `Success` today):
```sql
SELECT parent_data_domain, data_domain, src_system_id, tgt_system_id, status, is_active, integration_code
FROM   ns90_gn_staging.gn_lookup_dependent_integrations WHERE driver_data_domain = 'ItemReceipt';
```

**B, after each run.** Headers and lines landed per run; the driver ID is the orchestrator's instance ID.
```sql
SELECT 'headers' what, land_driver_id, COUNT(*) n, MIN(land_datetime) first_landed, MAX(land_datetime) last_landed
FROM   ns90_ns_landing.ns_land_transaction
WHERE  recordtype = 'itemreceipt' AND tgt_system_id = 'monkey-sports-sbx.ADW'
AND    id IN (29804, 30306, 31753, 31854, 31855, 34607)
GROUP  BY land_driver_id
UNION ALL
SELECT 'lines', land_driver_id, COUNT(*), MIN(land_datetime), MAX(land_datetime)
FROM   ns90_ns_landing.ns_land_transaction_line
WHERE  tgt_system_id = 'monkey-sports-sbx.ADW' AND transaction IN (29804, 30306, 31753, 31854, 31855, 34607)
GROUP  BY land_driver_id ORDER BY 1, 2;
```

**D, after each run.** Every status the common line orchestrator wrote in the last 30 minutes; ADMIN has the flashback privilege.
```sql
SELECT versions_starttime, versions_operation, status
FROM   ns90_gn_staging.gn_lookup_dependent_integrations
       VERSIONS BETWEEN TIMESTAMP SYSTIMESTAMP - INTERVAL '30' MINUTE AND SYSTIMESTAMP
WHERE  driver_data_domain = 'ItemReceipt'
ORDER  BY versions_startscn NULLS FIRST;
```

| Run | What to do | Pass if |
|---|---|---|
| T1 | Run the fixed orchestrator once | The log shows `UpdateStatusReady` before `InvokeToLand`, `a37` = 'false', a ~15 s wait, then the status check returns `Y`. Query B shows 6 headers **and 14 lines** under the new run ID. In D, note any value between Ready and Success. If there is none, the first wait must be longer than the longest line landing. |
| **T2** | Run again immediately, with no SQL in between | **Same as T1 under the new run ID. This is the L2 acceptance test.** |
| T2b | Only with L3 in place, so landing calls prep: after T2, run the INFO query at the end of `INT2\adw\prep\CALL_REFERENCE_UUID_TEST.sql` | Every prep header's `CALL_REFERENCE_ID` equals its `UUID_NEXT_PREP` value. This is the first live proof that the prep MERGE writes the D-UUID value (1 Dec). Nothing is eligible to send: all 6 headers stay `Hold`. |
| T3 (optional) | Set `PAGE_SIZE` to 2 for GetItemReceipts | ceil(n/2) pages, the reset first on each page, 6 headers and 14 lines. Set `PAGE_SIZE` back to 100 afterwards. |
| T4 (optional) | Note the row's `INTEGRATION_CODE`, set it to a code that doesn't exist (e.g. `NS_EXTR_TO_LAND_ADW_TRAN_LINX`), and run | D shows FAILED or FAULT, the status check returns `F`, the job is Failed and the watermark doesn't move. If D shows something else, the poll SQL must include the common orchestrator's real values before L3. |
| T4b | Restore `INTEGRATION_CODE` and run | The lines land again with no manual reset. |

## Results

**T1: 1 Dec 2026, 08:03:48–08:04:15 UTC (13:33 IST), run `vOCzwe1dEfG_bvHglGCnEA`. The landing (L2) passed; prep failed.**

ADW evidence is saved in `INT2\adw\tests\results\T1_20261201-142704_*.txt` (scripts `L2_P0_BASELINE.sql`, `L2_POSTRUN_EVIDENCE.sql`, `L2_POSTRUN_BLAST_RADIUS.sql`).

| Check | Result |
|---|---|
| Reset before landing | The dependent row went `Ready` at 08:03:48, which is before the header land started at 08:03:50. Then `Processing` at 08:03:57 and `Success` at 08:04:03, one cycle (X5). No other dependent row changed during T1, apart from SalesOrder's own 15-minute reset at 07:58:48. |
| Poll on, first wait | 15.8 s from the end of the header land to the end of the landing. Lines landed before prep, and the landing ended after the lines (X3). The 24 Nov run took 0.2 s and ended before the lines. |
| Query B | **6 headers and 14 lines** under the new run ID. |
| Extra receipts (B2) | 2, because the override window is open-ended: 23185 IR0000084 (RMA0000041) and 81378 IR0000127 (RMA0000056). One line each, no Narvar RMA number or store, no disposition key. |
| Land headers | All 8 are `Ready to Sync` again (re-landing resets `PREP_STATUS`), waiting for a working prep. |
| L3 gate | Prep was called once, after the landing succeeded. |
| Prep | **Failed** in 0.8 s: TransformData calls `NS90_NS_STAGING.NS2LOOP_LAND_TO_PREP_ITEMRECEIPT_PKG.NS_TRANSFORM_ITEMRECEIPT_DATA` (Stussy's package, not in ADW; PLS-00201). The 6 prep rows are unchanged. Prep 01.00.0000 has the same defect. |
| Send safety | Eligible to send 0. No `ADW_Send_for_NVAR_*` job has ever been audited. Watermark rows 0. |

**Fix:** prep **01.00.0002** with TransformData re-pointed to `NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG` (the user: "Yes, build it", 1 Dec). Then activate it (the user's yes) and run **T2**. T2 re-lands, runs the fixed prep and gives T2b.

**T2: 1 Dec 2026, 09:23:48 UTC, run `6lfyou1oEfGcpusWuuQ_iQ`, prep 01.00.0002 active. PASS. L2 is accepted, and so is T2b.**

Evidence is in `INT2\adw\tests\results\T2_20261201-181350_*.txt`.

| Check | Result |
|---|---|
| Wait and order | 15.8 s wait after the header land; lines landed before prep; landing ended after the lines (X3). The run took 19 s. |
| Query B | 6 headers and 14 lines under T2's run ID. B2: the same 2 extra receipts (23185, 81378). |
| Prep | Success (`9ccyX-1oEfGO7MOnEV7MIg`). All 8 prep rows are `Hold` and built from this run's lines: `recv = from_run` for every row (X4). |
| **T2b** | Every prep row's `CALL_REFERENCE_ID` is its UUIDv5 ("already the UUID", 8/8). The plain-SQL recomputation matches (X7, 8 PASS), and `CALL_REFERENCE_UUID_TEST` passes 21/21. |
| Send safety | Eligible 0. No `ADW_Send_for_NVAR_*` job audited. Watermark rows 0. |

## Still to confirm live
- **Answered by T1:** the common line orchestrator writes `Processing` between `Ready` and `Success` on the success path. The live lookup has both wait keys (15 and 2), read through the API by the OIC session.
- Which status values the common line orchestrator (`NETSUITE_DEPENDEN_INTEGRAT_ORCHE`, not in any export) writes while running, on success and on failure (T1, T4 and Query D).
- That the live `ITEM_RECEIPT_CONFIG_LOOKUP` has both wait keys.
- That the deployed orchestrator still matches the 13-Nov export.
- That OIC never runs two instances of this orchestrator at once.

Note: the end-to-end *send* test doesn't need this fix (see `E2E_TEST_SETUP_77KWNE5.sql`). Running the landing orchestrator **after** that setup and before sending would undo it. Once L3 is in place, such a run also calls prep, which can start the send early.
