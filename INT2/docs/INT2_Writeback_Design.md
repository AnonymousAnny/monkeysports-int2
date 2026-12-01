# INT2: writing the Narvar result back to the NetSuite item receipt

Decision paper for IDD FR 10–11 (Q1c, N4, B1), dated 30 Nov 2026. It is based on a read-only review of IDD v0.3, the packages and notes in this folder, the OIC exports and the chat transcript; nothing in OIC, ADW, NetSuite or Narvar was changed.

**Recommendation.** Add four item receipt fields (§1). Write them from a **separate ADW → NetSuite write-back** (option b, §2) that sends only **final** results. **Gate the landing query** on the status so that a write-back never re-lands a receipt (§3). In NetSuite **Fail is final**, because ADW has already retried; a user resends by fixing the data and setting **Ready** (§4).

## 1. Fields (N4)

All four are item receipt body fields with no defaults, named like Michael's RMA fields:

| IDD field | Proposed ID | Type |
|---|---|---|
| Narvar Sync Status | `custbody_mhi_ms_narvar_sync_status` | List `customlist_mhi_ms_narvar_sync_status`: Ready, Success, Fail |
| Narvar Response ID | `custbody_mhi_ms_narvar_response_id` | Free-Form Text |
| Narvar Sync Date/Time | `custbody_mhi_ms_narvar_sync_datetime` | Date/Time |
| Narvar Integration Error | `custbody_mhi_ms_narvar_int_error` | Long Text (at most 3,900 characters sent) |

A blank status means "not processed yet", so nothing has to set Ready on new receipts (this closes A2/Q2). The gate uses this field rather than the shared `custbody_ns90_int_load_flag` (this closes Q1b). Users only ever set the status to Ready; the other three fields can be Inline Text.

| Prep `NVAR_LOAD_STATUS` | Written to the item receipt |
|---|---|
| Ready to Sync, Processing, Retry; Hold without a Narvar RMA number | Nothing |
| Success | Success, with `NVAR_RESPONSE_ID` and `NVAR_SYNC_DATETIME` (UTC); the error is cleared |
| Failed | Fail, with `NVAR_LOAD_ERROR_MSG` and the attempt count |
| Hold with a Narvar RMA number | Fail, with "Not sent: <Hold reason>" |

## 2. Mechanism

In **(a)**, the Narvar worker sends `PATCH /services/rest/record/v1/itemReceipt/{id}` after each POST, through `NS_REST_CONN`. That connection uses token-based auth and already runs SuiteQL. In **(b)**, a separate ADW → NetSuite orchestrator/worker, following the NS90 INTX.4/5 pattern, reads the final rows from `NVAR_PREP_ITEM_RECEIPT`. It sends the same PATCH and tracks its own status.

| | (a) Inline | (b) Separate |
|---|---|---|
| Sees every final state | **No.** Three are set outside the worker: Failed on the 5th attempt (package), rows of a stopped worker (`ASSIGN_BATCHES`) and Hold (prep) | **Yes**, it reads ADW |
| NetSuite down | The write is lost, and recovering it needs a sweep, which is (b) | Retry with back-off |
| Load on NetSuite | A receipt save inside the Narvar loop, up to 5 at once | One at a time |
| Delay / build | Seconds / one invoke | Up to 15 min / 6 columns, a small package, a cloned orchestrator/worker |

**Precedent.** The only NetSuite write in the five exported projects is Stussy's `ADW_SEND_FOR_BKMN_ITEM_PREV_WORK`, which is a form of (a). It sets `custitem_mhi_stussy_bleckman_int_stat` to 3 or 4 on its final rows, and its landing query only takes items where that field is 1. So "final states plus a status gate" is already a framework pattern. That worker has no retry, though, and one NetSuite fault skips all of its remaining items. **Choose (b):** ADW decides the final state, so ADW should drive the write-back.

## 3. The re-land loop

`GetItemReceipts` picks receipts up by `t.lastModifiedDate`, which changes on any edit. So every write-back re-lands the receipt, and prep resets any row not at Success to `Ready to Sync` with 0 attempts. Writing **Fail** would then resend to Narvar every 15 minutes, forever. Writing **Success** wastes one cycle before prep suppresses the receipt. All three rules are needed:

1. **Write only final states** (§1). Writing Retry would land the receipt again and reset its attempt count, so the retries would never stop.
2. **Gate the landing query.** This is the IDD's "primary gate"; the built query lacks it only because the field didn't exist yet. Add `and (t.custbody_mhi_ms_narvar_sync_status is null or t.custbody_mhi_ms_narvar_sync_status = <READY_ID>)`. Success and Fail receipts then never re-land; Ready ones still do. Once the field exists, the gate can go live before the write-back, because every receipt stays blank until then.
3. **Prep backstop.** Keep the Suppressed rule for Success. Also suppress a re-landed **Failed** row unless its landed status is Ready; this covers a re-land that happens before the Fail reaches NetSuite. A suppressed row re-queues its write-back only if NetSuite doesn't already show the result.

Today's Suppressed rule alone stops the loop for Success, but not for Fail.

## 4. Failure handling and retries

- **Narvar (unchanged).** 429, 5xx and timeouts go to Retry after 15, 30, 60 and 120 minutes, and fail on the 5th attempt. Other 4xx errors fail at once. This replaces the IDD 2.2.2 rule that retries a Fail on every run, which would resend a permanent 4xx every 15 minutes.
- **Resend.** The user fixes the data and sets Ready, and the next cycle sends the receipt once. Ready on a Success doesn't resend (FR 9): prep suppresses it, and the write-back restores Success.
- **Write-back.** 204 is success. 429, 5xx, timeouts, the concurrency limit and 401/403 are retried with the same back-off, then fail after 5 attempts. 400 (a bad value or a locked period) and 404 fail at once. A stopped worker's rows go back to Retry after 120 minutes. A write-back error never touches `NVAR_LOAD_STATUS` and never causes a resend.
- **Monitoring.** In ADW, watch `NS_WB_STATUS` for rows that are Failed, or Pending for more than 1 hour. In NetSuite, a saved search on Fail is the users' work queue.

## 5. Changes per component

**NetSuite (Michael).** Create the list and the 4 fields. Give the role behind the `NS_REST_CONN` token Edit on Item Receipt. A PATCH saves the whole receipt, so check item receipt scripts, workflows and locked periods. Sandbox test: a PATCH on IR0000108 returns 204, and the gated query then skips that receipt.

**OIC lookups.** In `QUERY_CONFIG_LOOKUP`, row `monkey-sports-sbx.ADW|GetItemReceipts`, add the gate and `BUILTIN.DF(t.custbody_mhi_ms_narvar_sync_status) as custbody_nvar_sync_status` for prep. Put the list value IDs in `ITEM_RECEIPT_CONFIG_LOOKUP`. Add an `ItemReceiptWriteback` row to `BATCH_OPTIONS_LOOKUP` (1 instance, batch 50, total 200) and 2 rows to `JOB_AUDIT_LOOKUP`.

**OIC integrations.** The Narvar worker stays **unchanged**. Add `ADW_Send_for_NS_ItemReceiptWB_Orchestrator` and `_Worker`, cloned from the Narvar pair once that pair passes its test. Each cycle, the prep integration invokes the new orchestrator right after its Narvar orchestrator call, when the write-back count is above 0. In the cloned worker, replace the POST with:

```
PATCH /services/rest/record/v1/itemReceipt/{ITEM_RECEIPT_ID}   (NS_REST_CONN)
{"custbody_mhi_ms_narvar_sync_status": {"id": "<SUCCESS_ID|FAIL_ID>"}, "custbody_mhi_ms_narvar_response_id": "<id>",
 "custbody_mhi_ms_narvar_sync_datetime": "2026-11-30T10:15:42Z", "custbody_mhi_ms_narvar_int_error": ""}
```

**ADW.**
- **`NVAR_PREP_ITEM_RECEIPT`.** Add `NS_WB_STATUS` (null / Pending / Processing / Success / Retry / Failed), `NS_WB_WORKER_ID`, `NS_WB_ATTEMPTS`, `NS_WB_NEXT_RETRY_DATE`, `NS_WB_DATETIME` and `NS_WB_ERROR_MSG`, and index `NS_WB_STATUS`. `NS90_LOAD_FLAG` can't be the marker: it covers only Success and doesn't record the NetSuite update.
- **Send package.** A Success in `UPDATE_BATCH_STATUS` or a Failed in `mark_error` sets `NS_WB_STATUS` to Pending.
- **Prep package.** Hold with an RMA number sets Pending, and the MERGE re-arm sets null. Step 2 adds rule 3 of §3, and re-queues a suppressed row only if the landed status doesn't already show its result.
- **New `PREP_TO_NS_ITEM_RECEIPT_WB_PKG`.** It has the send package's five procedures, working on the `NS_WB_*` columns. Add self-test cases for it. At go-live, run a backfill that sets Pending on final rows that have an RMA number.

**IDD (for the correction draft).** In 2.2.2, Primary Gate becomes "blank or Ready", Failed Records becomes "final, with retries in ADW", and the field IDs are added. In FR 11, "eligible for retry" means automatic retries, then Ready. In 2.2.7 step 6 and INTY.5, the write-back becomes its own ADW → NetSuite step.

## Open questions

1. Approve (b) and the rule "Fail is final; set Ready to resend"? This changes IDD 2.2.2 and FR 11.
2. Hold: write it as Fail with its reason (proposed), add a fourth value "Hold", or don't write it?
3. Should Sync Date/Time be set on Success only (as in the IDD), or on the final failure too?
4. Is `X-Request-ID` acceptable as the Response ID until W-D5 is confirmed?
5. Is a delay of up to 15 minutes acceptable, or should the write-back be chained to each Narvar run?
6. For Michael: the field IDs, the role permission, and any item receipt scripts, workflows or period locks.
