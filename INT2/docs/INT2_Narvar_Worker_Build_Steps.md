# INT2: ADW → Narvar build steps (INTY.4 / INTY.5)

Template: Stussy `ADW_Send_for_BKMN_RMA_Orchestrator` / `ADW_Send_for_BKMN_RMA_Worker` (`STUSSY_DEV-NS90_ADW2BKMN`).
Package: `NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG` ([PREP_TO_NVAR_ITEM_RECEIPT_PKG.sql](../adw/send/PREP_TO_NVAR_ITEM_RECEIPT_PKG.sql)). It has been compiled in MHI ADW since 30 Nov 2026.

> **Do not clone the reference worker as-is.** It has four bugs that would send records twice, drop results, or send nothing once there is more than one worker or more than one record per page. Section 4 and the bug table say what to change.

Decisions applied:

| # | Decision |
|---|---|
| W-D1 | **(a)** One batch can mix stores. Each record carries `SYSTEM_ID = <store>.NVAR`, and the worker looks up that store's credentials per record. |
| W-D2 | INT1 convention: `sharedLookupValue(<COMMON>, 'CONNECTION_CONFIG_LOOKUP', 'SYSTEM_ID', <store>.NVAR, 'ACCESS_TOKEN' / 'ACCOUNT_ID', '')`. |
| W-D3 | `NARVAR_RMA_REST` security policy **None**. `Authorization` and `X-Narvar-Shop-Domain` are sent as headers on every call. **Not applied yet:** INT1's extract runs on the same connection (step 1). |
| W-D4 | The status update carries `RESPONSE_ID` and `RESPONSE`, which fill `NVAR_RESPONSE_ID`, `NVAR_RESPONSE` and `NVAR_SYNC_DATETIME`. |
| W-D5 | Per Narvar's spec, success is **201 Created with no body**, so there's no acknowledgement ID. Store the response's `X-Request-ID` header as `RESPONSE_ID` (see [INT2_Narvar_POC_Results.md](INT2_Narvar_POC_Results.md)). Treat any 2xx as success until the first real approval confirms it. |
| Credential | **The approval call needs the store's RMA Post Credentials** (Narvar admin → Settings → Advanced). INT1's read token gets 401 on `POST /merchant/returns/approval`. Step 4c.1 must read those credentials, not INT1's `ACCESS_TOKEN`. They go in `CONNECTION_CONFIG_LOOKUP` row `<store>.NVAR_POST` (decision D3 in [OIC_BUILD_LOG.md](OIC_BUILD_LOG.md)). |

How the package behaves (the worker relies on this):

| Behavior | Detail |
|---|---|
| Worker IDs | `<prefix>-<guid>_<n>`, unique per `ASSIGN_BATCHES` call, even when OIC passes the same prefix twice |
| Results | Each result counts once. A replayed or late error entry does nothing, and a Success is always recorded. |
| Bad entries | An unknown external ID, an unknown status or a missing worker ID raises **ORA-20001**. Valid entries in the same call are still saved. |
| Stopped workers | If a worker reads no page for 120 min, its rows become `Retry` with one attempt counted. After 5 attempts they become `Failed`. |
| Times | All times are UTC, so results don't depend on the session time zone |

---

## 0. Order of work

1. **ADW (done 30 Nov):** compile `PREP_TO_NVAR_ITEM_RECEIPT_PKG.sql`.
2. **ADW:** run [PREP_TO_NVAR_ITEM_RECEIPT_PKG_SELFTEST.sql](../adw/send/PREP_TO_NVAR_ITEM_RECEIPT_PKG_SELFTEST.sql). It creates its own test rows, checks every rule above, then deletes the rows. Expect `0 failed`.
3. **ADW (done 30 Nov; recompiled 1 Dec for D-UUID):** recompile the prep package from [NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.sql](../adw/prep/NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.sql). The new version doesn't re-prepare a receipt while it is being sent. Since the 1 Dec recompile (decision D-UUID) it also sets `call_reference_id` to one fixed UUIDv5 per item receipt (see 4c.2). After compiling, run [CALL_REFERENCE_UUID_TEST.sql](../adw/prep/CALL_REFERENCE_UUID_TEST.sql) (read-only) and expect `21 passed, 0 failed`; it passed 21/21 on 1 Dec. Prep rows made before the recompile keep their old numeric `call_reference_id` until their receipts are landed and prepared again.
4. **OIC:** the connection (step 1) and lookups (step 2).
5. **OIC:** the worker (step 4), then the orchestrator (step 3), because the orchestrator invokes the worker.
6. **OIC:** change the prep integration (step 5), then re-enable prep in the landing orchestrator (step 6).
7. **Test:** follow step 7.

---

## 1. Connection `NARVAR_RMA_REST`

| Setting | Value |
|---|---|
| Connection URL | Narvar API base URL, the same one INT1 uses (the one you used in Postman as `narvarBaseUrl`) |
| Security policy | **None** (change it from Basic Auth) |

**Not done. Don't change it on your own.** INT1's extract runs on this connection: INT1's `NARVAR_RMA_REST` in `MS_DEV-NS90_NVAR2ADW` is an override of COMMON's (live OIC read, 30 Nov). Agree the change with INT1's owner, who then re-tests INT1. Until then, the connection's Basic Auth can clash with the worker's own `Authorization` header.

## 2. Lookups

**Common project, `CONNECTION_CONFIG_LOOKUP`.** Confirm there is one row per Narvar store (INT1 already uses these):

| SYSTEM_ID | ACCESS_TOKEN | ACCOUNT_ID |
|---|---|---|
| `hockey-monkey-us-staging.NVAR` | INT1's credential, as INT1 sends it. The INT2 worker doesn't use it: it reads `ACCESS_TOKEN` from row `<store>.NVAR_POST` (D3). | the shop domain, e.g. `hockey-monkey-us-staging.myshopify.com`. The worker reads this one. |

The worker builds `SYSTEM_ID` from the prep `STORE_NAME` (`LOWER(TRIM(store_name)) || '.NVAR'`). The store list value in NetSuite must therefore equal the lookup prefix.

**`BATCH_OPTIONS_LOOKUP`.** The `ItemReceipt` row already exists (5 instances / batch size 4 / 100 total). That's fine for test. Raise it before go-live.

**`JOB_AUDIT_LOOKUP`.** Add 3 rows; the Job column must match the integration name exactly.

| Job | JobName | SourceSystem | SourceEntity | TargetSystem | TargetEntity | DataDomain |
|---|---|---|---|---|---|---|
| `NS_Prepare_ADW_for_NVAR_ItemReceipt` | NS Item Receipt Land to Prep | ADW | NS_LAND_TRANSACTION | ADW | NVAR_PREP_ITEM_RECEIPT | ItemReceipt |
| `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` | ADW to Narvar Item Receipt Orchestrator | ADW | NVAR_PREP_ITEM_RECEIPT | Narvar | ReturnApproval | ItemReceipt |
| `ADW_Send_for_NVAR_ItemReceipt_Worker` | ADW to Narvar Item Receipt Worker | ADW | NVAR_PREP_ITEM_RECEIPT | Narvar | ReturnApproval | ItemReceipt |

---

## 3. Orchestrator `ADW_Send_for_NVAR_ItemReceipt_Orchestrator`

Clone `ADW_Send_for_BKMN_RMA_Orchestrator` (import the Stussy ADW2BKMN CAR into a scratch project first, the same way you did for the LOOP orchestrator). Rename it and set the version to 01.00.0000.

**Trigger:** keep it as-is: `numberOfInstances`, `totalRecordsToProcess`, `batchSize`, `driverId`, `tgt_system_id`.

| Step | Reference | Change to |
|---|---|---|
| apiKey assign | `sharedLookupValue(..., 'SYSTEMID_CONNTYPE', concat(tgt_system_id,'_API'), 'API_KEY')` | **Delete it.** Credentials are per record, in the worker (W-D1). |
| AuditStart / AuditEnd / AuditFailed | Job = BKMN orchestrator | Job = `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` |
| `AssignWorkers` (ADW) | `NS90_BKMN_PREPARED.PREP_TO_BKMN_RETURN_PKG.ASSIGN_BATCHES` | Re-run the adapter wizard and pick `NS90_NVAR_PREPARED` → `PREP_TO_NVAR_ITEM_RECEIPT_PKG` → `ASSIGN_BATCHES` (mapping below) |
| For-each worker ID → invoke worker | Passes apiKey. **Bug:** maps `workerId` from the whole `$AssignWorkers/.../OUT_WORKER_IDS_ITEM` list, so every worker gets all IDs joined, or only the first. | Invoke `ADW_Send_for_NVAR_ItemReceipt_Worker`. Map `workerId` from the **for-each variable** (`$eachWorker/OUT_WORKER_IDS_ITEM`), re-dragged by hand. Also pass `driverId` and `batchSize`. **No apiKey.** |

The `AssignWorkers` parameters:

| Parameter | Map from |
|---|---|
| `NUM_PROCESSES` | numberOfInstances |
| `WORKER_ID_PREFIX` | the orchestrator's own instance ID (`$self` … `instanceId`), as the reference does |
| `TOTAL_RECORDS` | totalRecordsToProcess, which must be > 0; 0 or blank assigns nothing |
| `P_TGT_SYSTEM_ID` | tgt_system_id |

The package returns only the workers that received records. An empty array means nothing is due, and the run ends cleanly.

## 4. Worker `ADW_Send_for_NVAR_ItemReceipt_Worker`

Clone `ADW_Send_for_BKMN_RMA_Worker`. Rename it, set the version to 01.00.0000, and remove the `apiKey` field from the trigger.

**Design change from the reference:** save **each record's result right after its POST**, as a one-entry `UPDATE_BATCH_STATUS` call. Don't collect results in a page-wide list. The reference's list (`ADWStatus`) is a global variable that is never cleared, so every page re-sends all earlier pages' results. And if the single end-of-page write fails, every record on the page is re-queued, including the ones Narvar already accepted. Delete the `ADWStatus` stitches (`AppendSuccessStatus`, `AppendErrorStatus`, `AssignAllStatustoADWRequest`) and the end-of-page `UpdateStatusinADW` invoke.

**Loop (keep the reference structure):** `position = 0`, `hasValues = true`; **while** `hasValues`:

**4a. `GetTransformedDataFromADW`.** Re-run the wizard and pick `PREP_TO_NVAR_ITEM_RECEIPT_PKG.RETURN_NVAR_ITEM_RECEIPT_DATA`.

| Parameter | Map from |
|---|---|
| `P_WORKERID` | workerId |
| `P_NVAR_BATCHSIZE` | batchSize |
| `P_POSITION` | position |
| `P_LOAD_PROCESS_ID` | the instance ID |
| `P_DRIVER_PROCESS_ID` | driverId |

The output is `O_ITEM_RECEIPTS`: headers, each with a nested `ITEMS` list.

**4b. Stop conditions:**
- If `O_STATUS = 'E'`, **throw a fault** with `O_ERROR_MSG`, so AuditFailed fires. This is a database error, not the end of data.
- If `O_ITEM_RECEIPTS` is empty, set `hasValues = false`.

**4c. For each item receipt.** Call the for-each variable `eachIR`; it is the current `O_ITEM_RECEIPTS_ITEM`. Every mapping below takes `EXTERNAL_ID` and the other fields from `$eachIR`, **never** from `$GetTransformedDataFromADW/.../O_ITEM_RECEIPTS_ITEM`, which is the whole page. Run each record inside its own scope with a fault handler.

1. **Credentials (assign):**
   - `accessToken = sharedLookupValue(<COMMON_PROJECT_ID>, 'CONNECTION_CONFIG_LOOKUP', 'SYSTEM_ID', concat($eachIR/SYSTEM_ID, '_POST'), 'ACCESS_TOKEN', '')`. This reads the RMA Post Credentials row `<store>.NVAR_POST` (D3), as built.
   - `accountId = sharedLookupValue(<COMMON_PROJECT_ID>, 'CONNECTION_CONFIG_LOOKUP', 'SYSTEM_ID', $eachIR/SYSTEM_ID, 'ACCOUNT_ID', '')`

   If `accessToken` is empty, save **Failed** with "No Narvar credentials for <SYSTEM_ID>" (as in step 4) and skip the call.
2. **REST invoke `PostReturnApproval`** on `NARVAR_RMA_REST`: `POST /merchant/returns/approval`, JSON request and response. Build the request and response samples from the Postman T1 request and the POC response.
   - **Headers:**
     - `Authorization` ← accessToken
     - `X-Narvar-Shop-Domain` ← accountId, falling back to `$eachIR/SHOP_DOMAIN`
     - `Content-Type` = application/json
   - **Body:**

     | Narvar field | From `$eachIR` |
     |---|---|
     | `rma_number` | `RMA_NUMBER` |
     | `call_reference_id` | `CALL_REFERENCE_ID`. The spec requires a **UUID**. Since decision D-UUID (1 Dec 2026), the prep fills it with **one fixed UUIDv5 per item receipt** (`NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.CALL_REFERENCE_UUID`): UUID version 5 under `NAMESPACE_URL` of the name `urn:monkeysports:int2:itemreceipt:<SRC_SYSTEM_ID>:<ID>`, lower case, where `ID` is the receipt's NetSuite internal ID. Example: `5318183-sb1.NS` / 29804 (IR0000107) → `ba67d5fc-ea1a-559e-8442-5dedfcc44b15`. Retries and re-preps send the same value. |
     | `items[]` | one entry per `ITEMS` row |
     | `items[].item_sku` | `ITEM_SKU` |
     | `items[].item_id` | `NARVAR_ITEM_ID` (map only when not empty, **as a JSON number**: the spec types it as a Number, the Shopify line-item ID) |
     | `items[].quantity` | `QUANTITY` |
     | `items[].status` | `STATUS` |
   - **Success check:** the REST adapter faults on non-2xx, so reaching the next step means 2xx. Delete the reference's `Success?` router, which tests `status = '201'` and records any other 2xx as Failed. Or change its condition to "status starts with 2".
3. **Save the Success now:** invoke `UpdateStatusinADW` → `UPDATE_BATCH_STATUS` with a one-entry `INPUT_BATCHES`.

   | Field | Value |
   |---|---|
   | `WORKER_ID` | workerId |
   | `STATUS_VALUE` | `Success` |
   | `PROCESS_ID` | the instance ID |
   | `NVAR_EXTERNAL_ID` | `$eachIR/EXTERNAL_ID` |
   | `RESPONSE_ID` | Narvar's acknowledgement ID (which response field this is gets confirmed by the POC; leave it empty until then) |
   | `RESPONSE` | the raw response body |

   Put this invoke in a **nested scope** whose fault handler only logs. Narvar has already accepted the record, so a database blip here must not be recorded as a Narvar failure.
4. **Per-record fault handler** (POST failed). Repoint the reference's `UpdateErrorinForLoop` to `UPDATE_BATCH_STATUS`, **not** `UPDATE_BATCH_STATUS_EXCEPTION`. Send one entry with the same `WORKER_ID`, `PROCESS_ID` and `NVAR_EXTERNAL_ID` (from `$eachIR`), `ERROR_MSG` = fault reason and details, `RESPONSE` = the fault details, and `STATUS_VALUE` set by HTTP code:

   | HTTP code | `STATUS_VALUE` | Effect in the package |
   |---|---|---|
   | 429, 5xx, timeout | `Retry` | Back-off of 15 / 30 / 60 / 120 min. The record is `Failed` on the 5th attempt. |
   | other 4xx (unknown RMA, bad SKU, bad status) | `Failed` | Not retried. |
   | can't tell | `Error` | Treated as `Retry`. |

   On 429, also wait before the next record (as `RATE_LIMIT_WAIT` does in landing).

**4d.** Removed: there is no end-of-page status call any more (see the design change above).

**4e. Page-level catch** (the scope around the for-each). Point `updateErrorStatusinADW` at `UPDATE_BATCH_STATUS_EXCEPTION`:

| Parameter | Map from |
|---|---|
| `P_WORKER_ID` | workerId |
| `PROCESS_ID` | the instance ID |
| `STATUS_VALUE` | `Error` |
| `ERROR` | the fault text (a CLOB, so long texts are fine) |
| `P_WORKER_SIZE` | batchSize |
| `P_POSITION` | position |

This only changes records still `Processing` on that page, which are the ones not yet saved. Delete `UpdateADWErroeStatusinAPIInvocationError`: nothing invokes it, and it calls another system's package.

**4f.** Set `position = position + batchSize`.

**After the loop, `getSuccessCount` (ADW SQL):**

```sql
SELECT COUNT(*) FROM NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
WHERE nvar_load_worker_id = #worker_Id AND nvar_load_process_id = #process_Id AND nvar_load_status = 'Success'
```

Then run AuditEnd with Job = `ADW_Send_for_NVAR_ItemReceipt_Worker`.

**Reference bugs to fix, not copy:**

| Integration / step | Bug | Fix |
|---|---|---|
| Orchestrator, worker-invoke map (`processor_661`) | `workerId` comes from the whole `OUT_WORKER_IDS` list | Map it from `$eachWorker` (step 3) |
| Worker, `ADWStatus` global + `UpdateStatusinADW` | The list is never cleared, so earlier pages are re-sent each page; and one end-of-page write can re-queue accepted records | One-entry status write per record (4c.3 / 4c.4) |
| Worker, Success map (`processor_2603`) | Takes `EXTERNAL_ID` from the whole page, so with 2+ records no row matches | Map from `$eachIR` (4c) |
| Worker, `Success?` router | Only HTTP 201 counts as success | Any 2xx (4c.2) |
| Worker, `UpdateErrorinForLoop` | Step 4e of the previous version of this doc pointed it at the page-level procedure | `UPDATE_BATCH_STATUS`, one entry (4c.4) |
| Worker, `updateErrorStatusinADW` | Calls `PREP_TO_BKMN_ASN_PKG` | `UPDATE_BATCH_STATUS_EXCEPTION` (4e) |
| Worker, `UpdateADWErroeStatusinAPIInvocationError` | Calls `NS90_NRI_PREPARED.PREP_TO_NRI_ORDER_PREVIEW_PKG` | Delete it |
| Worker, `getSuccessCount` | Counts `BKMN_PREP_ASN` | Use the SQL above |
| Worker, error texts | Say "Failed to load NS" | "Failed to send to Narvar" |

---

## 5. Prep integration `NS_Prepare_ADW_for_NVAR_ItemReceipt`

**Don't edit the existing integration.** Create a **new version** (01.00.0000 → **01.00.0001**) and make these changes there. The same rule applies to every existing integration in this document.

| Step | Change |
|---|---|
| Prep call | Package `NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG`, procedure `NS_TRANSFORM_ITEMRECEIPT_DATA`, with `p_src_record_type = 'itemreceipt'` and `p_tgt_system_id` = the prep's trigger `tgtSystemId` (`monkey-sports-sbx.ADW` today; D8) |
| Record count for the batches | Call `PREP_TO_NVAR_ITEM_RECEIPT_PKG.GET_ELIGIBLE_COUNT(P_TGT_SYSTEM_ID, O_COUNT)`. If O_COUNT = 0, skip the invoke. |
| Invoke batches | Remove the two `ADW_SEND_FOR_LOOP_ITEMR_ORCHE` invokes and add one to `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` (input below) |
| Audit | Job = `NS_Prepare_ADW_for_NVAR_ItemReceipt` |

The input to the new orchestrator invoke:

| Field | Value |
|---|---|
| `numberOfInstances` | `BATCH_OPTIONS_LOOKUP` ItemReceipt `NumberOfInstances` |
| `batchSize` | `BatchSize` from the same row |
| `totalRecordsToProcess` | `min(O_COUNT, TotalRecordsToProcess)`, always > 0 |
| `driverId` | the prep driver ID |
| `tgt_system_id` | the prep's own trigger field `tgtSystemId`, which is `monkey-sports-sbx.ADW` today (as built, OIC log D8). It's the same value prep passes to `TransformData` and `GET_ELIGIBLE_COUNT`. |

`GET_ELIGIBLE_COUNT` also counts rows left by a stopped worker. That keeps the orchestrator running, so `ASSIGN_BATCHES` can move those rows to `Retry`.

## 6. Landing orchestrator `NS2NVAR_ItemReceipt_Orchestrator`

**In a new version (01.00.0001), not the existing one.** That version also carries the L2 fix in [L2_Fix_Dependent_Row_Reset.md](L2_Fix_Dependent_Row_Reset.md).

- **L3, corrected on 1 Dec (OIC log finding L3).**
  - Re-enable **only** `InvokeLandtoPrep` (i6, route sc16, currently `1 = 2`). Point it at `NS_Prepare_ADW_for_NVAR_ItemReceipt`, and gate it on `jobStatus = 'Success'`.
  - **Don't** re-point `InvokeLandtoPrepWhileError`. It runs only after a fault, so it would prep partial landings. In 01.00.0001 it sits disabled in route `PrepWhileErrorDisabled` (C11).
  - The Integration wizard needs the prep to be active first.
  - Still to decide: L3 goes into 01.00.0001 before it's activated, or into a 01.00.0002.
- **Before L3 and before any send (OIC log finding C1):** turn off the `ITEM_RECEIPT_CONFIG_LOOKUP` override flags, or don't schedule landing. While they're on, every landing run re-lands every receipt, and prep resets `Retry`/`Failed` rows to `Ready to Sync`. That bypasses the send's back-off and its 5-attempt cap.
- **L2 (built on 30 Nov in 01.00.0001, not active):** reset the dependent-integration row to `Ready` at the start of every run. Without it, the second run lands headers but no lines.

---

## 7. Test (staging store only)

1. **ADW self-test.** Run `PREP_TO_NVAR_ITEM_RECEIPT_PKG_SELFTEST.sql` and expect `0 failed`. It needs no real data.
2. **Narvar POC.** Run the approval tests from the run sheet in [INT2_Narvar_POC_Results.md](INT2_Narvar_POC_Results.md) (`narvar_poc.ps1` with the bodies in `poc-bodies/`, one call at a time); steps 3 and 5 (T1, T5) settle W-D5. **Never send a prep payload by hand, not even with a fresh `call_reference_id`:** section 1 of [PREP_TO_NVAR_ITEM_RECEIPT_PKG_TEST.sql](../adw/send/PREP_TO_NVAR_ITEM_RECEIPT_PKG_TEST.sql) is a preview only. Its `call_reference_id` is the receipt's permanent UUID (D-UUID) and its RMA is a real return: after `E2E_TEST_SETUP_77KWNE5.sql` that is 77KWNE5, which is reserved for the worker's end-to-end send. Update 4c steps 2–3 with the real success code and the response ID field.
3. **Test data.** You need at least 3 prep rows in `Ready to Sync`, which means a Narvar RMA number, store and line disposition. Today all 6 real rows are on `Hold`.
4. **OIC.** Run the worker orchestrator with `numberOfInstances=2`, `batchSize=1`, `totalRecordsToProcess=<count>`, `tgt_system_id=monkey-sports-sbx.ADW`. That gives 2 workers with 2+ pages each, which exercises the mappings that one record per run hides.
5. **Check ADW.**
   - No row of the run is left in `Processing`.
   - Each row is `Success` with `NVAR_RESPONSE_ID` / `NVAR_SYNC_DATETIME` filled, or `Retry` / `Failed` with `NVAR_LOAD_ERROR_MSG`.
   - `RETRY_COUNT` is at most 1 per row.
6. **Check Narvar.** The return timeline (T0) shows exactly one approval per RMA.
7. **End to end.** Landing orchestrator → prep → worker, in one run.

## Still open

| # | Item |
|---|---|
| W-D5 | Narvar success code, response ID field, duplicate behavior (POC T1 / T5). `call_reference_id` is one fixed UUIDv5 per item receipt (D-UUID, 4c.2), the same on every retry and re-prep, so if Narvar ignores repeats, a corrected re-send of the same receipt would be ignored too. If Narvar also keeps the ID of a failed call (the two spec versions disagree), that includes a re-send after a failure. |
| B1 / N4 / Q1c | Write-back of Success / Response ID / Error to the NetSuite item receipt. Until then the result is only in ADW. Note: if the write-back edits the item receipt, the next landing re-lands it and prep resets `Failed` / `Retry` rows to `Ready to Sync` with 0 attempts, so the write-back must not re-arm landing. |
| L2 | Dependent row reset in the landing orchestrator |
| Q26 | Multiple stores. The worker already routes per record; landing currently picks only the first `.NVAR` target. |
