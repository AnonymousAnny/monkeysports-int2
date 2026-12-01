# INT2: IDD and FLM corrections to match the build

**For:** Thomas Angelo, owner of the IDD *MonkeySports_IDD_Narvar_RMA* v0.3 (11/6/2026)
**Covers:** IDD §2.2 (INT2: NetSuite RMA Item Receipt to Narvar Return Approval), the INT2 content elsewhere in the IDD (§1.3.2, a table misplaced in §2.1.2, the appendix), and the FLM v0.1 tab “Item Receipts - Narvar”
**Build status, 30 Nov 2026:** landing and prep are tested in the sandbox. The ADW send package is compiled and self-tested. The OIC send orchestrator and worker were created in the new project `MS_DEV-NS90_ADW2NVAR` and are being built; they are not activated. The Narvar approval call has not been authorised yet.

## Summary

The IDD still describes the first INT2 design. The team agreed to build first and correct the documents afterwards. This file lists the corrections, each with its evidence.

What changed from the IDD:

1. **Landing** uses the shared `NS_LAND_TRANSACTION` and `NS_LAND_TRANSACTION_LINE` tables, filled by SuiteQL through the existing land integrations. There is no `NS_LAND_ITEM_RECEIPT` table and no saved search. Tested on 24 Nov: 6 receipts, 14 lines.
2. **The queries** read `createdfrom`, subsidiary and location from the mainline. They use the real field IDs, have no bind variables, and exclude accounting lines.
3. **Prep:** `NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG` writes `NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT` and `_LINE`. It adds two statuses that only INT2 uses: `Hold` and `Suppressed`.
4. **Send:** `NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG`, five procedures. Its self-test passed 35 of 35 checks on 30 Nov.
5. **Narvar POC (30 Nov):** reads work, but the approval call refuses the read API key with 401. Approvals need the store's separate **RMA Post Credentials**, which we don't have yet. They will go in the lookup row `<store>.NVAR_POST` (decided 30 Nov). Narvar's spec says success is 201 with no body, so the `X-Request-ID` header is stored as the Response ID.
6. **`call_reference_id`** is a UUID, as the IDD shows, but one per Item Receipt, not one per call: `uuid5(NAMESPACE_URL, 'urn:monkeysports:int2:itemreceipt:' + SRC_SYSTEM_ID + ':' + ID)` in lower case, where `ID` is the Item Receipt internal ID. A receipt keeps it for life: retries and re-prep reuse it, and Narvar ignores a repeated ID, according to its spec (decision D-UUID, 1 Dec).
7. **Not built:**
   - the NetSuite write-back and its four Item Receipt fields (a design is proposed and awaits approval);
   - the disposition and reject reason line fields, which are waiting on NetSuite;
   - the Narvar `item_id` lookup;
   - the shipment_status and timeline calls.

What's in this file:

| Section | Content |
|---|---|
| 1 | 31 IDD corrections |
| 2 | 11 FLM corrections and 10 rows to add |
| 3 | Replacement text R-1 to R-7: queries, sample body, package contract, objects, statuses, delta rules |
| 4 | 31 open questions, and the ones the build has closed |

**Evidence codes** used in the “Why” columns. The files are in the INT2 build folder; ask the developer for copies.

| Code | Source |
|---|---|
| BUILD | `INT2_Narvar_Worker_Build_Steps.md` (30 Nov) |
| POC | `INT2_Narvar_POC_Results.md` (30 Nov), staging store `hockey-monkey-us-staging` |
| PREP-PKG | `NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.sql` |
| SEND-PKG | `PREP_TO_NVAR_ITEM_RECEIPT_PKG.sql` |
| SELFTEST | `PREP_TO_NVAR_ITEM_RECEIPT_PKG_SELFTEST.sql`: 35 of 35 checks passed, 30 Nov |
| DDL | `NS90_NVAR_PREPARED_ITEM_RECEIPT_DDL.sql` |
| OIC-LOG | `OIC_BUILD_LOG.md` (30 Nov): OIC send integrations and the decisions taken while building them |
| WB | `INT2_Writeback_Design.md` (30 Nov): proposed write-back design, not yet approved |
| LOG *date* | The build log for that date: team decisions and sandbox test results |
| Q*n*, N*n*, L*n*, B*n*, C*n*, W-D*n* | Tracking IDs from the build log and BUILD, repeated in section 4 |

---

## 1. IDD corrections

They are listed in IDD order. Quotes are verbatim; “…” marks a cut.

| # | IDD location | Says now | Should say | Why (evidence) |
|---|---|---|---|---|
| I-01 | §1.3.2 Narvar Authentication. §2.2.2 refers to it. | “Credentials are issued by Narvar per store and held in an OIC lookup keyed by store. The lookup name is TBD.” and “Username and Password are the Narvar RMA Post Credentials, generated per shop … and held in the per-store OIC lookup.” | Each store has **two** Narvar credentials. (1) The key INT1 uses, which also serves manual reads. We think it is a **read API key**, but that isn't confirmed (see I-02). It is in OIC `MS_DEV-NS90_COMMON` → `CONNECTION_CONFIG_LOOKUP`, key `SYSTEM_ID` = `<store>.NVAR` (e.g. `hockey-monkey-us-staging.NVAR`). Columns: `BASE_URL`; `ACCESS_TOKEN`, the whole `Authorization` value starting with `Basic `; `ACCOUNT_ID`, the shop domain. (2) The **RMA Post Credentials** (Narvar admin → Settings → Advanced → RMA Post Credentials), required for `POST /merchant/returns/approval`. We don't have them for staging yet. OIC will hold them in the same lookup, row `<store>.NVAR_POST` (e.g. `hockey-monkey-us-staging.NVAR_POST`), column `ACCESS_TOKEN`, with the full `Authorization` value. The shop domain still comes from the `<store>.NVAR` row. | POC T6 / T6b: the approval call returned 401 `{"status":"unauthorized"}` with two different read keys. Both keys get 200 on `GET /api/returns`: S1 for the OIC key, and the T6b read-back for the second key. BUILD “Credential” row. OIC-LOG decision D3 (30 Nov) for the `<store>.NVAR_POST` row. |
| I-02 | §2.1.1 bullet 2 and §2.1.2 Narvar Endpoint (Source) “Authentication”. These are INT1 rows, listed for consistency. | “…shop domains and RMA Post Credentials held in the per-store OIC lookup.” and “HTTP Basic over TLS using the per-store Narvar RMA Post Credentials…” | **Confirm before changing.** If Narvar confirms that INT1's token is a read API key, say INT1 reads with the store's read API key (I-01), not with the RMA Post Credentials. If it turns out to be the RMA Post Credentials without approval rights, leave these rows as they are. | POC T1 (30 Nov): INT1's token gets 200 on reads and 401 on the approval call. INT1's lookup NOTES call that token the RMA Post Credentials, so the 401 means either a read key or credentials without approval rights. Not settled yet. |
| I-03 | §2.1.2, inside INT1: the second “Delta / Incremental Extraction” table, below “Return Payload Fields Consumed” (page 9), and the paragraph after it | Primary Gate: “Narvar Sync Status = Ready on the Item Receipt.” Secondary Bound: “…taken from LAST_SUCCESSFUL_RUN_DATETIME in BATCH_CONTROL keyed on src_system_id = 'NS' and data_domain = 'ItemReceipt'…” Watermark Advance: “Advanced only after every batch in the run has been dispatched and acknowledged.” | This is INT2 content. Move it to §2.2.2 and replace it with **R-7**. In short: there is no NetSuite status gate, because the field doesn't exist; the watermark is `NS90_SYSTEM.NS90_EXECUTION_DATA`, not `BATCH_CONTROL`; failed records are retried from ADW; the watermark advances after landing. Delete the paragraph that starts “The status flag is the primary gate and the timestamp is a safety bound…”. | LOG 10 and 13 Nov: the table was found while reading INT1. The header query (R-1) has no status filter. SEND-PKG retry rules. `ITEM_RECEIPT_CONFIG_LOOKUP` settings. |
| I-04 | §2.2.1 FR 1 | “Retrieve Item Receipts created in NetSuite against Narvar-sourced Return Authorizations, where the RMA receipt is complete and ready to be reported to Narvar.” | Retrieve every Item Receipt that was created from a Return Authorization and modified since the last run. Each receipt is sent on its own once it is prepared; nothing checks whether the RMA is fully received. A receipt with no Narvar RMA number, store or line disposition stays in ADW on `Hold` and is never sent. Once INT1 fills the RMA number, the header query also filters on `custbody_mhi_ms_narvar_rma_number is not null`. | The header query (R-1) has no completeness filter and no Narvar filter. PREP-PKG step 5 (Hold). The filter is pending (N3). Q8 is open. |
| I-05 | §2.2.1 FR 6 | “Partial receipts: only the quantities actually received are approved. Short or missing lines are sent as not_received.” | When an RMA line is received short, the shortfall is sent as an extra `items[]` entry with status `not_received` and quantity = RMA line quantity − quantity received on this receipt. RMA lines with nothing received on this receipt are **not** sent. The shortfall is calculated per receipt (open Q9). | PREP-PKG step 4b: `NOT_RECEIVED` entries are built only from RMA lines that have a received line on the same receipt. |
| I-06 | §2.2.1 FR 9 | “Each NetSuite Item Receipt is posted to Narvar exactly once. Re-processing an already-acknowledged Item Receipt is suppressed and logged.” | Describe how ADW enforces it. (1) A re-landed receipt whose prep row is already `Success` is not prepared again. Its land row gets `PREP_STATUS` = `Suppressed` and the message “Already acknowledged by Narvar; not prepared again.” (2) A receipt that is being sent (prep row `Processing`) is not re-prepared. (3) Each result is saved once, right after its POST, and replayed or late results are ignored. (4) Narvar ignores a repeated `call_reference_id`, according to its spec; POC test T5 will confirm. As a result, a receipt corrected in NetSuite after Narvar accepted it is not sent again (Q12). | PREP-PKG steps 1–3. SEND-PKG header rules. SELFTEST checks T7a, T7b, T13c and T14. |
| I-07 | §2.2.1 FR 10 | “On success, write the Narvar acknowledgement back to the NetSuite Item Receipt: set Narvar Sync Status to Success and populate the Narvar Response ID and Narvar Sync Date/Time.” | Not built: decision Q1c is open and the fields don't exist. The result is kept in ADW: `NVAR_LOAD_STATUS` = `Success`; `NVAR_RESPONSE_ID` = the `X-Request-ID` response header, since Narvar returns no acknowledgement ID; `NVAR_SYNC_DATETIME` in UTC. Add this rule for the future write-back: **it must not re-arm landing.** Editing the Item Receipt changes its last-modified date, so the receipt is landed again, and prep then resets any prep row that isn't `Success` to `Ready to Sync` with 0 attempts. A design that handles this has been proposed and awaits approval (WB). It uses a separate ADW → NetSuite write-back of final results only, and gates the landing query on a new status field. | BUILD W-D4, W-D5 and “Still open” B1. POC finding 2. PREP-PKG step 3: the merge resets every row except `Success`. WB §2–3. |
| I-08 | §2.2.1 FR 11 | “On failure, set Narvar Sync Status to Fail and populate Narvar Integration Error with the reason, leaving the record eligible for retry.” | Retries happen in ADW. HTTP 429, 5xx or a timeout sets `Retry`; the record is sent again after 15, 30, 60 and then 120 minutes, and becomes `Failed` on the 5th attempt. Any other 4xx (unknown RMA, bad SKU, bad status) sets `Failed`, with no retry. If a worker stops reporting for 120 minutes, each of its rows counts one failed attempt. The reason goes in `NVAR_LOAD_ERROR_MSG` and the fault detail in `NVAR_RESPONSE`. The NetSuite write-back of Fail is not built (Q1c). The write-back proposal (WB) would make a NetSuite Fail final: a user fixes the data and sets the status to Ready to send it again. That is pending approval. | BUILD 4c.4 and “How the package behaves”. SEND-PKG `mark_error` and `ASSIGN_BATCHES`. SELFTEST. WB §4. |
| I-09 | §2.2.2 NetSuite Endpoint (Source), rows “Pagination” and “Saved Search (Alternative)” | “limit and offset on the SuiteQL endpoint, ordered by ir.id” and “"Narvar Item Receipts Ready to Sync" — Created From: Type = Return Authorization and Narvar Sync Status = Ready. Saved search internal ID held in an OIC lookup.” | Pagination: page size 50, with offset paging by the framework, ordered by `t.id`. Delete the saved-search row: extraction is SuiteQL only. Add a **Query location** row. The header query is in the OIC lookup `QUERY_CONFIG_LOOKUP`, row `monkey-sports-sbx.ADW\|GetItemReceipts`, with `API_VERSION` v1, `PAGE_SIZE` 50, `PREFER` transient, `OFFSET` 0. The line query is in the ADW table `NS90_GN_STAGING.GN_LOOKUP_DEPENDENT_INTEGRATIONS`, row `DRIVER_DATA_DOMAIN` = `ItemReceipt`, `DATA_DOMAIN` = `ItemReceiptLine`. | Built and tested: 6 headers and 14 lines landed (LOG 24 Nov). There is no saved search. |
| I-10 | §2.2.2 Item Receipt Header Query | `ir.createdfrom as return_authorization_id`, `ra.{narvar_store_name_field_id} as narvar_store_name` and `and ir.custbody_narvar_sync_status = :ready_status_id` | Replace it with **R-1**, the query in use. The differences: (a) `createdfrom`, subsidiary and location come from the mainline join (`transactionline … mainline = 'T'`). (b) It selects `t.*` plus aliases that start with `custbody_`: the generic land step keeps only its own columns and `custbody*` / `cseg*` fields, which it puts in `CUSTOM_ATTRIBUTES`. (c) It uses the real field IDs. (d) It has no bind variables: the framework fills `[LAST_MODIFIED_DATETIME]`, which the query converts from UTC to the account time zone, `America/Denver`. (e) It has no sync-status filter (Q1b). (f) The `rma_number is not null` filter comes later (N3). | Sandbox tests: `ir.createdfrom` and `ir.subsidiary` aren't available on `transaction`; the query was verified on 42 receipts (LOG 13 Nov). The time zone matches the MonkeySports sales order, refund and deposit queries; Michael's fields were added on 24 Nov (LOG 24 Nov). |
| I-11 | §2.2.2 Item Receipt Line Query | `where irl.transaction = :transaction_id and irl.mainline = 'F' and irl.taxline = 'F'` | Replace it with **R-2**. The differences: (a) it adds `accountinglinetype IS NULL`, because without it IR0000108 returns three rows (1, −1, 1) for one unit received. (b) It joins the RMA line through `PreviousTransactionLineLink` (`linktype = 'ShipRcpt'`) to get the RMA line ID and quantity, which the `not_received` calculation needs. (c) The SKU is aliased `custcol_nvar_sku`, because the generic line land keeps only its own columns and `custcol*` fields. (d) It uses `[REFERENCE_VALUES]`, filled by the dependent-integration framework, instead of `:transaction_id`. (e) Disposition and reject reason get added once the NetSuite fields exist (N1, N2). | LOG 13 Nov: IR0000108 test; RMA line link verified. LOG 24 Nov: 14 item lines landed, with no accounting lines. |
| I-12 | §2.2.2 NetSuite Custom Fields Required | Narvar Store Name row: “… Field type TBD.” The queries use the IDs `custbody_narvar_rma_number`, `custcol_narvar_disposition` and `custbody_narvar_sync_status`. | Replace the table with the real state of each field. **Narvar RMA Number:** `custbody_mhi_ms_narvar_rma_number`, free-form text, RMA body. It exists, and stays empty until INT1 fills it. **Narvar Store:** `custbody_mhi_ms_narvar_store`, list `customlist_mhi_ms_narvar_store`. It exists. Its values are the Shopify handles `hockey-monkey-us-staging`, `hockey-monkey-ca-staging`, `baseball-monkey-staging`, `goalie-monkey-staging` and `lacrosse-monkey-staging`. **Narvar Disposition and Narvar Reject Reason** (Item Receipt line): not created yet; requested from Michael Bottone. **Narvar Sync Status, Integration Error, Sync Date/Time and Response ID** (Item Receipt body): not created and not used by the build. They are needed only if the write-back or a NetSuite gate is confirmed (Q1b, Q1c). WB proposes the IDs `custbody_mhi_ms_narvar_sync_status` (list: Ready, Success, Fail), `custbody_mhi_ms_narvar_response_id`, `custbody_mhi_ms_narvar_sync_datetime` and `custbody_mhi_ms_narvar_int_error`; these are not approved. | SuiteQL tests, 24 Nov: both RMA fields return 200, and the list returns 5 active values. `custcol_narvar_disposition` returns 500. |
| I-13 | §2.2.2 Narvar Endpoint (Target), row “Body” | “rma_number, call_reference_id (required, unique per call) and an items array carrying item_id or item_sku, quantity and status.” | The body has `rma_number`; `call_reference_id`, a lower-case version 5 UUID made from the Item Receipt; and `items[]` with `item_sku` (always), `quantity` (a whole number) and `status`. `call_reference_id` = `uuid5(NAMESPACE_URL, 'urn:monkeysports:int2:itemreceipt:' + SRC_SYSTEM_ID + ':' + ID)`, where `SRC_SYSTEM_ID` is the source system the receipt was landed from (e.g. `5318183-sb1.NS`) and `ID` is its NetSuite internal ID. There is one `call_reference_id` per Item Receipt for its whole life, reused on every retry and every re-prep, not a new one per call. Narvar ignores a repeated ID, according to its spec (O-05). `item_id` is not sent. Neither are `remove_not_received_items`, `auto_approve` or `process_refund`, so Narvar's defaults apply. | PREP-PKG: `call_reference_uuid(h.src_system_id, h.id) AS call_reference_id` (decision D-UUID, 1 Dec). `CALL_REFERENCE_UUID_TEST.sql`, 1 Dec: 21 of 21 checks passed, including the 6 test receipts against values computed in Python. POC, “Narvar spec, version shared with MHI”: `call_reference_id` is “String, uuid, required”. The UUID replaces the Item Receipt ID that FLM Seq 2 says was confirmed to Narvar in the 11/3 reply (F-02). BUILD 4c.2 body mapping. POC finding 6: `item_sku` is enough, and `item_id` is the Shopify line item ID. |
| I-14 | §2.2.2 Narvar Endpoint (Target), row “Authentication” | “HTTP Basic over TLS using the per-store Narvar RMA Post Credentials held in the per-store OIC lookup (see section 1.3.2).” | HTTP Basic with the store's RMA Post Credentials. The read API key in `CONNECTION_CONFIG_LOOKUP` row `<store>.NVAR` is refused with 401. The worker sets the headers on every call, per record, so one batch can hold several stores. `Authorization` comes from row `<store>.NVAR_POST` (`ACCESS_TOKEN`). `X-Narvar-Shop-Domain` comes from row `<store>.NVAR` (`ACCOUNT_ID`), or from the prep `SHOP_DOMAIN` when that is empty. The OIC connection `NARVAR_RMA_REST` is to be switched to security policy None, with the headers set per call; this hasn't been done yet. | POC T6 / T6b. BUILD W-D1, W-D3, the “Credential” row and 4c.2. OIC-LOG decision D3; the connection change is still pending. |
| I-15 | §2.2.2 Narvar Endpoint (Target), row “Rate Limiting” | “X-Rate-Limit-Limit, X-Rate-Limit-Remaining and X-Rate-Limit-Reset are returned on every response.” | Keep it and add what was observed on staging (`GET /api/returns`, 30 Nov). The limit is 500 calls per window, and `x-rate-limit-reset` counts seconds: 44 s were left at the first call. The window length and the limit on the approval endpoint are not confirmed, and no 429 has been seen. The worker treats a 429 as `Retry` and waits before the next record. | POC S1 and finding 4. BUILD 4c.4. |
| I-16 | §2.2.2 Narvar Endpoint (Target), row “Schema Status” | “Exact request and response schema to be confirmed against the Narvar RMA API contract — see Gaps.” | Replace it with a **Success response** row. Success is 201 Created with no body, according to the Narvar Shopify RMA spec. There is no acknowledgement ID, so the `X-Request-ID` header, which every Narvar response carries, is stored as the Response ID (`NVAR_RESPONSE_ID`). The worker treats any 2xx as success. This hasn't been observed yet, because no approval call has been authorised (POC step 3, which needs the RMA Post Credentials). | POC finding 2. BUILD W-D5. |
| I-17 | §2.2.2 Narvar Endpoint (Target): add an **Error responses** row | No error responses are described. | Seen in the POC: 401 `{"status":"unauthorized"}` when the approval was sent with a read key, and 403 `{"status":"forbidden"}` with an empty `Authorization` header. In the spec but not seen yet: 422 `{"status":"invalid_parameters","message":"…"}` and 429 `{"status":"Too Many Requests"}`. The responses to an unknown RMA and to an invalid status come from POC steps 1–2. The worker maps 429, 5xx or a timeout to `Retry`, any other 4xx to `Failed`, and anything it can't classify to `Error`, which the package handles as `Retry`. | POC T6, T6b and finding 3. BUILD 4c.4. |
| I-18 | §2.2.2 Sample Request Body | `"call_reference_id": "{uuid}"` and `"item_id": "{narvar_item_id}"` | Replace it with **R-3**. The `{uuid}` is right, but it is the receipt's own UUID from I-13, not a new one per call, and there is no `item_id`. The POC request bodies use their own test UUIDs on purpose (version 5 for T1, T5 and T5c, random version 4 for T2, T6b and T7), so each test call stands alone; T5 reuses T1's ID to test the duplicate rule. Production sends each receipt's own UUID, e.g. `ba67d5fc-ea1a-559e-8442-5dedfcc44b15` for IR0000107. | As in I-13. POC run sheet. |
| I-19 | §2.2.2 Narvar Endpoint (Secondary — Shipment Status) | “Advance the return shipment state where the NetSuite receipt must also move the shipment leg” | Not part of the build: the worker only calls `POST /merchant/returns/approval`. Keep it as an open item, together with the 2.2.5 question about sending the reject reason as a note. | BUILD §4. |
| I-20 | §2.2.2 Narvar Endpoint (Verification) | Purpose: “Called after the approval post to confirm the return advanced to approved and that the refund was released”. Authentication: “As per the target endpoint above”. | The worker doesn't call it; it is used by hand to check test results. `GET https://szero.narvar.com/api/v1/returns/{rma_number}/timeline_items` returns 200. The body is `{data:[{by_user, user, description, rma_enabled, status, timeline_item_type, timestamp}]}`: a `data` array, not the single object shown in the public spec. Authentication: the read API key works; the RMA Post Credentials haven't been tried on this call. | POC T0. |
| I-21 | §2.2.2 Disposition Mapping | The 7-row table, e.g. “Received — restock” → “approved” | Keep the table, and add a note. For now, a CASE in the prep package maps these names, written with an em dash, an en dash or a hyphen, and also accepts the exact Narvar states. Any other value, or an empty one, leaves the line status empty and puts the receipt on `Hold`. It becomes a lookup once Danny's list arrives (Q11). The NetSuite field doesn't exist yet. | PREP-PKG step 4a. |
| I-22 | §2.2.3 Assumption 3 | “Warehouse disposition (restock, no restock, reject) is captured in NetSuite at the time of receipt, either on the Item Receipt line or on the originating RMA line.” | As built, the disposition is read from the Item Receipt line only. If MonkeySports records it on the RMA line, the line query can read it through the RMA line link it already has (Q7). | R-2. LOG 13 Nov. |
| I-23 | §2.2.4 Gaps 1, 6 and 8 | Gap 1: “Confirm the exact POST /merchant/returns/approval request and response schema, required identifiers, and success semantics…” Gap 6: “Confirm how a return with received and not-received lines is handled.” | **Gap 1:** partly closed; I-13, I-16 and I-17 give the request fields, success semantics and error formats. Still open: the real success response, the response to a duplicate, and the response to an unknown RMA. **Gap 6:** still open, and it now affects the build. Prep sends short quantities as `not_received` entries and doesn't send `remove_not_received_items`, so a partial receipt may put the return into Exception. Test T4 needs a staging return with 2 or more units, and none exists yet. **Gap 8:** INT2 sends neither `process_refund` nor `auto_approve`, so the defaults apply. | POC findings, and run sheet steps 7–8. BUILD 4c.2. |
| I-24 | §2.2.5 Open Questions | “Should Item Receipts created outside the Narvar return flow be excluded by Created From type alone, or also filtered by store / brand?” | Mark it partly answered. The build selects receipts by Created From type (`RtnAuth`). Receipts without a Narvar RMA number are held in prep, and the query will filter them out once N3 is done. No store filter is needed, because each record is routed to its own store's credentials. Keep the other 2.2.5 questions, and add the new ones from section 4. | R-1. PREP-PKG step 5. SEND-PKG `SYSTEM_ID`. |
| I-25 | §2.2.6 Oracle ADW Requirements | “NetSuite Return Authorization internal ID to Narvar rma_number (populated by INT1).”, “NetSuite item internal ID to Narvar item_id and sku.” and “NetSuite Subsidiary or Location to Narvar shop domain.” | Replace the four lookups. **rma_number:** no lookup; the header query reads it from the RMA field. **Store:** routed by the RMA's Narvar Store value, not by subsidiary or location. Prep derives `SHOP_DOMAIN` = `LOWER(TRIM(store)) \|\| '.myshopify.com'`, and the worker reads the credentials by `SYSTEM_ID` = `LOWER(TRIM(store)) \|\| '.NVAR'`. **Item:** no lookup. `item_sku` = `BUILTIN.DF(item)`, and `item_id` is not sent (Q4 is open). **Disposition:** the interim CASE in the prep package (I-21). Also list the lookups INT2 uses: `QUERY_CONFIG_LOOKUP`; `ITEM_RECEIPT_CONFIG_LOOKUP` (keys `monkey-sports-sbx.ADW\|…`); `CONNECTION_CONFIG_LOOKUP` in the common project; the `BATCH_OPTIONS_LOOKUP` row `ItemReceipt` (test values: 5 instances, batch size 4, 100 records); `JOB_AUDIT_LOOKUP` (3 INT2 jobs); and the line query row in the ADW table `GN_LOOKUP_DEPENDENT_INTEGRATIONS`. | PREP-PKG header merge. SEND-PKG. BUILD §2. FLM Seq 3 note: “IDD 2.2.6 still lists Subsidiary or Location to shop domain.” |
| I-26 | §2.2.7 step 2 (landing) | “Data Extraction and Landing in Oracle ADW via the NetSuite saved search into NS_LAND_ITEM_RECEIPT.” | `NS2NVAR_ItemReceipt_Orchestrator` extracts with SuiteQL (R-1). The existing `NS_Extract_to_Land_ADW_Transaction` (v06) lands the headers in the shared `NS90_NS_LANDING.NS_LAND_TRANSACTION`, with `RECORDTYPE` = `itemreceipt` and `TGT_SYSTEM_ID` = `monkey-sports-sbx.ADW`. The dependent-integration orchestrator then runs the generic line integration (`NS_EXTR_TO_LAND_ADW_TRAN_LINE` 01.00.0001), which lands the lines (R-2) in `NS_LAND_TRANSACTION_LINE`, linked by `HEADER_ID`. The watermark is in `NS90_SYSTEM.NS90_EXECUTION_DATA`. There is no `NS_LAND_ITEM_RECEIPT` table in the design. | The team decided on 24 Nov to land with the existing transaction land integrations, which the MonkeySports sales order flow also uses. Tested on 24 Nov: 6 headers, 14 lines. The `NS_LAND_ITEM_RECEIPT` / `_LINE` tables created during design are unused and will be dropped (C2). |
| I-27 | §2.2.7 step 3 (prep) | “Data Preparation and Transformation — quantity and disposition mapping via NS2NVAR_LAND_TO_PREP_ITEM_RECEIPT_PKG into the Narvar prep tables.” | `NS_Prepare_ADW_for_NVAR_ItemReceipt` calls `NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.NS_TRANSFORM_ITEMRECEIPT_DATA`. Note the spelling `ITEMRECEIPT`; the procedure has the same 13 parameters as Stussy's `NS2LOOP` package. It writes two tables. `NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT` has one row per Item Receipt, i.e. one approval call, with a unique `EXTERNAL_ID` equal to the land `NS90_ID`. `NVAR_PREP_ITEM_RECEIPT_LINE` has one row per `items[]` entry, with `LINE_SOURCE` = `RECEIVED` or `NOT_RECEIVED`. Then `GET_ELIGIBLE_COUNT` decides whether to call the send orchestrator. The status values are in R-6. | PREP-PKG. DDL. The schema name was chosen on 24 Nov. Prep test, 24 Nov: 6 receipts and 14 lines prepared, all 6 on `Hold`. At the time the RMA number, store and disposition were all missing; the disposition still is. |
| I-28 | §2.2.7 steps 4–5 (batches and send) | “Batches Creation and Send to Narvar Worker.” and “Data Creation in Narvar (return approval / refund release) via PREP_TO_NVAR_ITEM_RECEIPT_PKG plus the new OIC load worker.” | `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` calls `ASSIGN_BATCHES` and invokes `ADW_Send_for_NVAR_ItemReceipt_Worker` once per worker ID. The worker reads pages with `RETURN_NVAR_ITEM_RECEIPT_DATA` and POSTs each receipt. It saves each result right after its POST, with a one-entry `UPDATE_BATCH_STATUS` call. `UPDATE_BATCH_STATUS_EXCEPTION` is used only for a page-level fault. The package is `NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG`; its contract is in R-4. | SEND-PKG, compiled on 30 Nov. SELFTEST 35/35. OIC-LOG: both integrations were created on 30 Nov in the new project `MS_DEV-NS90_ADW2NVAR` (`ADW_SEND_FOR_NVAR_ITEMR_ORCHE` and `ADW_SEND_FOR_NVAR_ITEMR_WORKE`, 01.00.0000). They are being built per BUILD §3–4 and are not activated. |
| I-29 | §2.2.7 step 6 (write-back) | “Write-back of the Narvar acknowledgement, response ID, and sync status to the NetSuite Item Receipt.” | Not built; see I-07 (decision Q1c, fields N4). Until it is, the result is kept in ADW only. If the WB proposal is approved, this step becomes its own ADW → NetSuite orchestrator and worker, and the IDD text should then describe it. | BUILD “Still open” B1. WB §2 and §5. |
| I-30 | §2.2.7: add two blocks | INT2 has no “Oracle ADW Endpoint” or “NS90 Objects” block; INT1 has both. | Add **R-5** (INT2 objects) and **R-6** (status values). Mark `Hold` and `Suppressed` as statuses that only INT2 uses and that aren't in the framework (decisions Q28, Q29). | With no INT2 block, INT1's ADW table was read as INT2's during the build (LOG 10 Nov). PREP-PKG, SEND-PKG and the DDL column comment. |
| I-31 | §3 Appendix, INTY.2 to INTY.5 (generic text) | “…update the corresponding {DATAPOINT} record status in NetSuite to "Landed".”, “Update records Marketplace_LOAD_STATUS to "Queued" state…”, “Updates their status to InProcess…”, “Update NetSuite fulfilment with status and Marketplace id.” and “Retries each failed record up to five times per day, with retries resuming the next day…” | Leave the generic appendix as it is, and add an INT2 note to 2.2.7. INT2 doesn't mark anything “Landed” in NetSuite. `ASSIGN_BATCHES` sets `Processing`; INT2 has no `Queued` or `InProcess` status. Results are saved per record right after each POST, not once per page. Nothing updates NetSuite after the send while the write-back is open. Retries stop after 5 attempts with `Failed`, and nothing restarts them the next day (Q27, Q30). | SEND-PKG. BUILD §4 “Design change from the reference”. PREP-PKG and SEND-PKG `c_max_retry` = 5. |

---

## 2. FLM corrections, tab “Item Receipts - Narvar”

Columns use the FLM headers: D Source Field, E Source Type, G ADW LAND Table, H ADW LAND Column, I ADW PREP Table, J ADW PREP Column, O Transformation / Business Rule, P Lookup, R Status, T Notes / Open Question. For column R, these values are proposed: Built, Built – waiting on NetSuite field, Not built, Open.

| # | FLM row | Says now | Should say | Why (evidence) |
|---|---|---|---|---|
| F-01 | Seq 1 `rma_number` (sheet row 2): D, G, H, I, O, R | D “custbody_narvar_rma_number”. G / H “NS_LAND_ITEM_RECEIPT” / “NARVAR_RMA_NUMBER”. O “Direct. Read through ir.createdfrom. Set on the RA by INT1.” R “Proposed”. | D `custbody_mhi_ms_narvar_rma_number` (free-form text). G / H `NS90_NS_LANDING.NS_LAND_TRANSACTION` / `CUSTOM_ATTRIBUTES` `$.custbody_nvar_rma_number`. I `NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT`. O: Direct. Read from the RMA joined through the mainline `createdfrom` and aliased `custbody_nvar_rma_number`. If missing, the receipt goes on Hold. Set on the RA by INT1. R: Built; the field stays empty until INT1 fills it. | R-1. PREP-PKG. LOG 24 Nov field tests. |
| F-02 | Seq 2 `call_reference_id` (row 3): G, H, O, R, T | G / H “NS_LAND_ITEM_RECEIPT” / “ITEM_RECEIPT_ID”. O “NetSuite Item Receipt internal ID, cast to string. Must be unique per call. Narvar ignores a repeated call_reference_id.” T “IDD 2.2.2 sample body still shows {uuid}. The Item Receipt ID was confirmed to Narvar in the 11/3 reply.” | G / H `NS_LAND_TRANSACTION` / `SRC_SYSTEM_ID` and `ID`. O: `uuid5(NAMESPACE_URL, 'urn:monkeysports:int2:itemreceipt:' + SRC_SYSTEM_ID + ':' + ID)`, in lower case, where `ID` is the NetSuite Item Receipt internal ID; e.g. `5318183-sb1.NS` and 29804 (IR0000107) give `ba67d5fc-ea1a-559e-8442-5dedfcc44b15`. One value per Item Receipt for life, reused on retries and re-prep. Narvar ignores a repeated `call_reference_id`. R: Built. T: The IDD sample's `{uuid}` is right (I-18). The UUID replaces the Item Receipt ID confirmed to Narvar in the 11/3 reply (decision D-UUID, 1 Dec). Still open: what Narvar returns for a repeated ID, and whether it also ignores a retry after a failed call (POC T5, O-05). | PREP-PKG `call_reference_uuid(h.src_system_id, h.id)`. `CALL_REFERENCE_UUID_TEST.sql` 21/21. POC, “Narvar spec, version shared with MHI”. POC finding 7. |
| F-03 | Seq 3 store → `X-Narvar-Shop-Domain` (row 4): D, E, G, H, J, O, P, R, T | D “Narvar Store Name (custom, TBC)”. E “TBD”. O “…The same lookup row supplies the store's RMA Post Credentials for Basic auth.” P “Store name to Narvar shop domain and credentials (per-store OIC lookup, IDD 1.3.2)”. R “TBD”. T “Field ID and type TBD per IDD 2.2.2 custom fields table.” | D `custbody_mhi_ms_narvar_store`, landed through `BUILTIN.DF`; the list value is the Shopify handle. E select (list `customlist_mhi_ms_narvar_store`). G / H `NS_LAND_TRANSACTION` / `CUSTOM_ATTRIBUTES` `$.custbody_nvar_store_name`. J `STORE_NAME` and `SHOP_DOMAIN`. O: Prep sets `SHOP_DOMAIN` = `LOWER(TRIM(store)) \|\| '.myshopify.com'`. The worker finds the store's lookup rows by `SYSTEM_ID` = `LOWER(TRIM(store)) \|\| '.NVAR'`. Row `<store>.NVAR` holds the read key and the shop domain (`ACCOUNT_ID`). The RMA Post Credentials that approvals need go in row `<store>.NVAR_POST`. If the store is missing, the receipt goes on Hold. P `MS_DEV-NS90_COMMON` `CONNECTION_CONFIG_LOOKUP`: `<store>.NVAR` for the shop domain, and `<store>.NVAR_POST` for the RMA Post Credentials, added once Narvar issues them. R: Built; the credentials are still to come from Narvar. T: Field resolved; IDD 2.2.6 corrected (I-25). Still open: confirm each handle is the store's myshopify subdomain (Q17). | LOG 24 Nov: Michael's fields and the 5 list values. PREP-PKG. SEND-PKG. POC T6 / T6b. OIC-LOG decision D3. |
| F-04 | “Approval Items” section row (row 5): O | “One entry per Item Receipt line. Units of the same item with different dispositions are sent as separate entries.” | One entry per Item Receipt line with a quantity above 0 (`RECEIVED`). Add one `not_received` entry for each RMA line received short on this receipt (`NOT_RECEIVED`; new rows N-06 and N-07). Units of the same item with different dispositions are sent as separate entries. | PREP-PKG steps 4a and 4b. |
| F-05 | Seq 4 `item_sku` (row 6): D, G, H, O, P, R, T | G / H “NS_LAND_ITEM_RECEIPT_LINE” / “SKU”. O “BUILTIN.DF(irl.item). Narvar takes item_id or item_sku.” P “NetSuite item internal ID to Narvar item_id and sku (IDD 2.2.6)”. | D `item`, read as `BUILTIN.DF(tl.item)` and aliased `custcol_nvar_sku`. G / H `NS_LAND_TRANSACTION_LINE` / `CUSTOM_ATTRIBUTES` `$.custcol_nvar_sku`. O: `BUILTIN.DF(tl.item)`. Always sent. If missing, the receipt goes on Hold. P: none; no lookup is built. R: Built. T: keep the current note and add Q4: `BUILTIN.DF(item)` isn't always the `MS…` code; item 7744 shows the name “SLB Sideline Bag Black”. | R-2. POC finding 6: Narvar SKUs use the same `MS…` codes. LOG 24 Nov. |
| F-06 | Seq 5 `item_id` (row 7): G, H, J, O, R | G / H “NS_LAND_ITEM_RECEIPT_LINE” / “ITEM_ID”. O “Narvar item_id from the lookup. Send when available, else send item_sku only.” R “TBD”. | G / H `NS_LAND_TRANSACTION_LINE` / `ITEM`, the NetSuite internal ID, kept in prep as `NS_ITEM_ID`. J: `NARVAR_ITEM_ID` stays empty. O: Not sent, because there is no lookup. Narvar's `item_id` is the Shopify line item ID, and `item_sku` is enough. R: Not built (optional). | PREP-PKG: `NARVAR_ITEM_ID` is always NULL. POC finding 6. |
| F-07 | Seq 6 `quantity` (row 8): G, H, O, R, T | G / H “NS_LAND_ITEM_RECEIPT_LINE” / “QUANTITY_RECEIVED”. O “…Short or missing quantities are sent as not_received.” | G / H `NS_LAND_TRANSACTION_LINE` / `QUANTITY`. O: `ROUND(quantity)` of each received line with a quantity above 0. When an RMA line is received short, the shortfall goes in an extra `not_received` entry (N-07). RMA lines with nothing received on this receipt are not sent. R: Built. T: add Q9 (the shortfall is calculated per receipt) and Q10. | PREP-PKG steps 4a and 4b. |
| F-08 | Seq 7 `status` (row 9): D, G, H, J, O, P, R | D “custcol_narvar_disposition”. G / H “NS_LAND_ITEM_RECEIPT_LINE” / “DISPOSITION”. P “NetSuite disposition to Narvar item processing state”. R “TBD”. | D: field not created yet; that ID returns 500. Once it exists, it lands under the alias `custcol_nvar_disposition`. G / H `NS_LAND_TRANSACTION_LINE` / `CUSTOM_ATTRIBUTES` `$.custcol_nvar_disposition`. J `STATUS` (mapped) and `DISPOSITION` (raw value). O: add that an interim CASE in the prep package does the mapping, and an unknown or empty value puts the receipt on Hold. P: the interim CASE in `NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG`, to become a lookup. R: Built – waiting on NetSuite field (N1, N2) and Danny's list (Q11). | LOG 24 Nov. PREP-PKG step 4a. |
| F-09 | Seq 8 `reject_reason` (row 10): D, G, H, I, J, R | D “custcol_narvar_reject_reason”. G / H “NS_LAND_ITEM_RECEIPT_LINE” / “REJECT_REASON”. I and J are empty. | D: field not created yet. G / H `NS_LAND_TRANSACTION_LINE` / `CUSTOM_ATTRIBUTES` `$.custcol_narvar_reject_reason`. I / J `NVAR_PREP_ITEM_RECEIPT_LINE` / `REJECT_REASON`, stored but not sent. R: Built – waiting on NetSuite field. | DDL. PREP-PKG step 4a. |
| F-10 | All rows, columns G and I | The table names have no schema, e.g. “NS_LAND_ITEM_RECEIPT” and “NVAR_PREP_ITEM_RECEIPT”. | Add the schemas: `NS90_NS_LANDING.` for land tables and `NS90_NVAR_PREPARED.` for prep tables. | DDL. PREP-PKG. |
| F-11 | Tab “Lookups” | It has no INT2 rows; all 4 rows are INT1 (“Narvar RMA”). | Add 3 INT2 rows. (1) Store → shop domain and credentials: the domain is derived; in `CONNECTION_CONFIG_LOOKUP`, row `<store>.NVAR` holds the read key and the shop domain, and row `<store>.NVAR_POST` holds the RMA Post Credentials. (2) Disposition → Narvar state: the interim CASE, later a lookup built from Danny's list. (3) NetSuite item → Narvar `item_id`: not built, optional. | I-25. |

### Rows to add to the FLM tab

| # | Source (NetSuite) | ADW LAND | ADW PREP | Target or use | Status |
|---|---|---|---|---|---|
| N-01 | Item Receipt `tranid`; line `linesequencenumber` | `NS_LAND_TRANSACTION.TRANID`; line `LINESEQUENCENUMBER` | `TRANID`, `NS90_SOURCE_REC_NAME`; line `ITEM_RECEIPT_LINE_SEQ` | Trace only, not sent | Built |
| N-02 | RMA internal ID: mainline `tlm.createdfrom` | `CUSTOM_ATTRIBUTES` `$.custbody_nvar_created_from` | `RMA_ID` | Trace | Built |
| N-03 | RMA document number: `ra.tranid` | `$.custbody_nvar_rma_tranid` | `RMA_TRANID` | Trace | Built |
| N-04 | Subsidiary and location: mainline `tlm.subsidiary`, `tlm.location` | `$.custbody_nvar_subsidiary`, `$.custbody_nvar_location` | `SUBSIDIARY`, `LOCATION` | Trace only; not used for routing | Built |
| N-05 | `lastmodifieddate`, `createddate` | `LASTMODIFIEDDATE`, `CREATEDDATE` | `NS90_SOURCE_UPDATE_DATE_TIME`, `NS90_SOURCE_CREATE_DATE_TIME` | Delta watermark (R-7) | Built |
| N-06 | RMA line ID: `PreviousTransactionLineLink.previousline` with `linktype = 'ShipRcpt'` | line `$.custcol_nvar_rma_line_id` | line `RMA_LINE_ID` | Groups the `not_received` calculation | Built |
| N-07 | RMA line quantity: `ral.quantity` | line `$.custcol_nvar_rma_line_qty` | line `RMA_LINE_QTY` and `QTY_RECEIVED`. When the RMA quantity is higher than the quantity received on this receipt, prep adds a `NOT_RECEIVED` line: `QUANTITY` = the difference, `STATUS` = `not_received`, `EXTERNAL_ID` = `<header EXTERNAL_ID>_NR_<RMA line ID>` | A Narvar `items[]` entry (`item_sku`, `quantity`, `status`) | Built |
| N-08 | Store credentials | OIC `CONNECTION_CONFIG_LOOKUP`, row `<store>.NVAR_POST`, column `ACCESS_TOKEN` | `SYSTEM_ID` = `LOWER(TRIM(STORE_NAME)) \|\| '.NVAR'`, computed by `RETURN_NVAR_ITEM_RECEIPT_DATA`; the worker reads the `_POST` row for that store | Request header `Authorization` (Basic, RMA Post Credentials) | Decided 30 Nov (OIC-LOG D3). The row is added once Narvar issues the credentials. BUILD step 4c.1 still describes reading the `<store>.NVAR` row, whose key the approval endpoint refuses. |
| N-09 | Narvar response | none | `NVAR_RESPONSE_ID` ← the `X-Request-ID` header; `NVAR_RESPONSE` ← response or fault detail; `NVAR_SYNC_DATETIME` ← ADW time of the Success, in UTC; `NVAR_LOAD_ERROR_MSG` ← error reason | Stored in ADW | Built in the package; the OIC mapping is being built |
| N-10 | Write-back from ADW to the NetSuite Item Receipt | none | `NVAR_LOAD_STATUS`, `NVAR_RESPONSE_ID`, `NVAR_SYNC_DATETIME`, `NVAR_LOAD_ERROR_MSG` | Narvar Sync Status, Narvar Response ID, Narvar Sync Date/Time, Narvar Integration Error | Not built; the NetSuite fields don't exist (N4, Q1c) |

---

## 3. Replacement text

### R-1. Header SuiteQL (replaces the §2.2.2 header query)

It is stored in OIC lookup `QUERY_CONFIG_LOOKUP`, row `monkey-sports-sbx.ADW|GetItemReceipts`, on one line; it is formatted here for reading.

```sql
select t.*,
       tlm.createdfrom                             as custbody_nvar_created_from,
       tlm.subsidiary                              as custbody_nvar_subsidiary,
       tlm.location                                as custbody_nvar_location,
       ra.tranid                                   as custbody_nvar_rma_tranid,
       ra.custbody_mhi_ms_narvar_rma_number        as custbody_nvar_rma_number,
       BUILTIN.DF(ra.custbody_mhi_ms_narvar_store) as custbody_nvar_store_name
from transaction t
join transactionline tlm on tlm.transaction = t.id and tlm.mainline = 'T'
join transaction ra      on ra.id = tlm.createdfrom and ra.type = 'RtnAuth'
where t.type = 'ItemRcpt'
  and t.lastModifiedDate > FROM_TZ(TO_TIMESTAMP(REPLACE(REGEXP_SUBSTR('[LAST_MODIFIED_DATETIME]', '^.*Z'), 'Z', ''),
                                   'YYYY-MM-DD"T"HH24:MI:SS.FF'), 'UTC') AT TIME ZONE 'America/Denver'
order by t.id
```

- **Pending (N3):** `and ra.custbody_mhi_ms_narvar_rma_number is not null`, added once INT1 fills the field.
- **Test results:** the version without the two Narvar fields landed 6 receipts on 24 Nov. The two fields were added to the query later that day, after Michael created them; check that the lookup row holds this version. No landing run with those fields filled on an RMA has been recorded yet.

### R-2. Line SuiteQL (replaces the §2.2.2 line query)

It is stored in ADW `NS90_GN_STAGING.GN_LOOKUP_DEPENDENT_INTEGRATIONS`, row `DRIVER_DATA_DOMAIN = 'ItemReceipt'`, `DATA_DOMAIN = 'ItemReceiptLine'`, `INTEGRATION_CODE = 'NS_EXTR_TO_LAND_ADW_TRAN_LINE'`, `VERSION = '01.00.0001'`, `TGT_SYSTEM_ID = 'monkey-sports-sbx.ADW'`.

```sql
SELECT tl.*,
       tl.transaction      AS headerid,
       tl.transaction      AS mainheaderid,
       BUILTIN.DF(tl.item) AS custcol_nvar_sku,
       ptll.previousline   AS custcol_nvar_rma_line_id,
       ral.quantity        AS custcol_nvar_rma_line_qty
FROM transactionline tl
LEFT JOIN PreviousTransactionLineLink ptll
       ON ptll.nextdoc = tl.transaction AND ptll.nextline = tl.id AND ptll.linktype = 'ShipRcpt'
LEFT JOIN transactionline ral
       ON ral.transaction = ptll.previousdoc AND ral.id = ptll.previousline
WHERE tl.transaction IN ([REFERENCE_VALUES])
  AND tl.mainline = 'F' AND tl.taxline = 'F' AND tl.accountinglinetype IS NULL
ORDER BY tl.transaction, tl.linesequencenumber
```

**Pending (N1, N2):** once Michael creates the two line fields, add `BUILTIN.DF(tl.<disposition field>) AS custcol_nvar_disposition` and `tl.<reject reason field> AS custcol_narvar_reject_reason`. The prep package already reads these two aliases.

### R-3. Sample request (replaces the §2.2.2 sample body)

```http
POST https://szero.narvar.com/merchant/returns/approval
Authorization: Basic {base64(RMA Post username:password)}
X-Narvar-Shop-Domain: hockey-monkey-us-staging.myshopify.com
Content-Type: application/json

{
  "rma_number": "{narvar_rma_number}",
  "call_reference_id": "ba67d5fc-ea1a-559e-8442-5dedfcc44b15",
  "items": [
    { "item_sku": "{sku}", "quantity": 1, "status": "approved" },
    { "item_sku": "{sku}", "quantity": 1, "status": "not_received" }
  ]
}
```

- `call_reference_id` is the receipt's UUID as a lower-case string (I-13), the same on every retry and re-prep. The sample shows IR0000107's: it was landed from `5318183-sb1.NS` with internal ID 29804, so the name is `urn:monkeysports:int2:itemreceipt:5318183-sb1.NS:29804`. Python's `uuid.uuid5(uuid.NAMESPACE_URL, name)` and the prep package both give `ba67d5fc-ea1a-559e-8442-5dedfcc44b15`.
- The second entry appears only when an RMA line was received short on this receipt (see I-05 and Gap 6).
- Expected response: 201 Created with no body. Keep its `X-Request-ID` header.

### R-4. Send package contract: `NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG`

All times are UTC, so results don't depend on the session time zone.

| Procedure | Called by | Parameters | Behaviour |
|---|---|---|---|
| `ASSIGN_BATCHES` | Send orchestrator | IN `NUM_PROCESSES`, `WORKER_ID_PREFIX`, `TOTAL_RECORDS` (must be > 0), `P_TGT_SYSTEM_ID`. OUT `OUT_WORKER_IDS` (a table of VARCHAR2). | 1. Rows left `Processing` by a worker that read no page for 120 minutes become `Retry`, with one attempt counted. 2. It claims up to `TOTAL_RECORDS` rows that are `Ready to Sync` or due for `Retry`, ordered by ID. It spreads them round-robin over `NUM_PROCESSES` worker IDs of the form `<prefix>-<guid>_<n>`, unique per call, and sets them to `Processing`. 3. It returns only the worker IDs that received rows; an empty list means nothing is due. |
| `RETURN_NVAR_ITEM_RECEIPT_DATA` | Worker, once per page | IN `P_WORKERID`, `P_NVAR_BATCHSIZE`, `P_POSITION`, `P_LOAD_PROCESS_ID`, `P_DRIVER_PROCESS_ID`. OUT `O_ITEM_RECEIPTS`, `O_STATUS` (`S` or `E`), `O_ERROR_MSG`. | A page is the worker's rows ordered by ID, starting at `P_POSITION`, with `P_NVAR_BATCHSIZE` rows (default 50). It returns only the rows still `Processing` for that worker. Each header has `EXTERNAL_ID`, `CALL_REFERENCE_ID`, `RMA_NUMBER`, `STORE_NAME`, `SHOP_DOMAIN`, `SYSTEM_ID` (= `LOWER(TRIM(STORE_NAME)) \|\| '.NVAR'`) and the other IDs, plus nested `ITEMS`: `ITEM_SKU`, `NARVAR_ITEM_ID`, `QUANTITY`, `STATUS`, `LINE_SOURCE`, received lines first. Each call also marks the worker as alive. An empty list is the end of data. `O_STATUS` = `E` is a database error, and the worker must fault. |
| `UPDATE_BATCH_STATUS` | Worker, right after each POST, with a one-entry list | IN `INPUT_BATCHES`, a table of `WORKER_ID`, `STATUS_VALUE`, `ERROR_MSG`, `PROCESS_ID`, `NVAR_EXTERNAL_ID`, `RESPONSE_ID`, `RESPONSE`. | `STATUS_VALUE` is `Success`, `Retry`, `Error` (handled as `Retry`) or `Failed`. A `Success` is recorded on a row that is `Processing`, `Retry` or `Failed`, whichever worker reports it, and is final; it sets `NVAR_RESPONSE_ID`, `NVAR_RESPONSE` and `NVAR_SYNC_DATETIME`. If the row was re-prepared with newer data in the meantime, the Success is only noted in `COMMENTS`. If the row is `Ready to Sync`, it is sent again, but with the same `call_reference_id` (I-13), which Narvar has just accepted, so by its spec Narvar ignores the call and the newer data is not applied (Q12). An error counts only while the row is `Processing` for that worker, so replays are ignored. `Retry` waits 15, 30, 60 and then 120 minutes, and the 5th attempt sets `Failed`. The procedure saves the valid entries, then raises ORA-20001 for an unknown external ID, an unknown status or a missing worker ID. |
| `UPDATE_BATCH_STATUS_EXCEPTION` | Worker, page-level fault only | IN `P_WORKER_ID`, `PROCESS_ID`, `STATUS_VALUE`, `ERROR` (CLOB), `P_WORKER_SIZE`, `P_POSITION`. | Each row in that page window that is still `Processing` gets one attempt counted. It becomes `Retry`, or `Failed` when `STATUS_VALUE` = `Failed` or the attempt limit is reached. |
| `GET_ELIGIBLE_COUNT` | Prep integration | IN `P_TGT_SYSTEM_ID`. OUT `O_COUNT`. | Counts rows that are `Ready to Sync`, due for `Retry`, or left `Processing` by a stopped worker. When the count is 0, the send orchestrator isn't called. |

### R-5. INT2 objects (new block for §2.2.7, like INT1's “NS90 Objects”)

| Object | INT2 as built |
|---|---|
| Data domain | `ItemReceipt` (lines: `ItemReceiptLine`) |
| Landing tables | `NS90_NS_LANDING.NS_LAND_TRANSACTION` (`RECORDTYPE` = `itemreceipt`) and `NS_LAND_TRANSACTION_LINE` (`HEADER_ID` → header `NS90_ID`). Key format: `<source>.ItemReceipt_<id>_<target>`, e.g. `5318183-sb1.NS.ItemReceipt_30306_monkey-sports-sbx.ADW`. |
| Landing target system ID | `monkey-sports-sbx.ADW`: one target for all stores. Each record is routed to its store by the worker. |
| Watermark | `NS90_SYSTEM.NS90_EXECUTION_DATA` (R-7) |
| Land-to-prep package | `NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.NS_TRANSFORM_ITEMRECEIPT_DATA` |
| Prep tables | `NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT` and `NVAR_PREP_ITEM_RECEIPT_LINE` |
| Prep-to-Narvar package | `NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG` (R-4) |
| OIC integrations | INTY.1 `NS2NVAR_ItemReceipt_Orchestrator`. INTY.2 `NS_Extract_to_Land_ADW_Transaction` (v06, existing); lines through the dependent-integration orchestrator and `NS_EXTR_TO_LAND_ADW_TRAN_LINE` (01.00.0001, existing). INTY.3 `NS_Prepare_ADW_for_NVAR_ItemReceipt`. INTY.4 `ADW_Send_for_NVAR_ItemReceipt_Orchestrator`. INTY.5 `ADW_Send_for_NVAR_ItemReceipt_Worker`. |
| OIC projects | `MS_DEV-NS90_NS2ADW`: the landing orchestrator, the land integrations and the prep integration. `MS_DEV-NS90_ADW2NVAR` (new, 30 Nov): the send orchestrator and worker. `MS_DEV-NS90_COMMON`: `CONNECTION_CONFIG_LOOKUP` and the audit integration. |
| Narvar connection | `NARVAR_RMA_REST`, shared from `MS_DEV-NS90_COMMON`, base URL `https://szero.narvar.com`. The headers are set per record. It still uses Basic Authentication; switching it to security policy None (BUILD §1) is pending. |
| Credentials | `CONNECTION_CONFIG_LOOKUP` row `<store>.NVAR`: the read key and the shop domain. Row `<store>.NVAR_POST`: the RMA Post Credentials, to be added. |
| OIC lookups | See I-25. |
| Build status, 30 Nov | Landing tested on 24 Nov. Prep package tested in ADW on 24 Nov. Send package self-tested on 30 Nov (35/35). Send orchestrator and worker created in OIC and being built, not activated. Prep integration change and re-enabling prep in the landing orchestrator: pending. Write-back: not built; a design is proposed (WB). |

### R-6. INT2 status values (new block for §2.2.7)

**Land rows,** `NS_LAND_TRANSACTION.PREP_STATUS` (the lines follow their header):

| Status | Meaning |
|---|---|
| `Ready to Sync` (or empty) | Set by landing, and set again whenever a receipt is landed again |
| `Processing` | Claimed by the prep package |
| `Success` | Prepared |
| `Suppressed` | Already acknowledged by Narvar, so not prepared again. **INT2-only** (Q29). |
| `Retry` / `Failed` | The prep package failed. `Failed` after 5 attempts, with no daily restart (Q27, Q30). |

**Prep rows,** `NVAR_PREP_ITEM_RECEIPT.NVAR_LOAD_STATUS`:

| Status | Meaning |
|---|---|
| `Ready to Sync` | Waiting for the send orchestrator |
| `Hold` | Data missing: RMA number, store or shop domain, no lines, or a line without status or SKU. The reason is in `NVAR_LOAD_ERROR_MSG`. Never sent. Checked again only when the receipt is landed again. **INT2-only** (Q28). |
| `Processing` | Claimed by a worker (`ASSIGN_BATCHES`) |
| `Success` | Narvar accepted the call (2xx). Final. |
| `Retry` | 429, 5xx, a timeout, or a stopped worker. Sent again when due, after 15, 30, 60 and then 120 minutes. |
| `Failed` | Any other 4xx, or the 5th attempt. Not retried. If the receipt is landed again, prep resets it to `Ready to Sync`. |

The worker reports one of `Success`, `Retry`, `Error` (handled as `Retry`) or `Failed` to the package. The appendix's `Queued` and `InProcess` aren't used.

### R-7. INT2 delta rules (replaces the table misplaced in §2.1.2)

| Item | As built |
|---|---|
| Gate | There is no NetSuite status gate, because Narvar Sync Status doesn't exist (Q1b). Every Item Receipt that was created from a Return Authorization and has `t.lastModifiedDate` after the watermark is landed. The write-back proposal (WB §3) would add a gate on the new status field, “blank or Ready”, so that a write-back never lands a receipt again. That is pending approval. |
| Watermark store | `NS90_SYSTEM.NS90_EXECUTION_DATA.LAST_SUCCESSFUL_DATETIME` for the `ItemReceipt` data domain, as the framework does it. It is not `BATCH_CONTROL`. |
| Time zone | The query converts the watermark from UTC to `America/Denver`. |
| Overlap buffer | INT2's `ITEM_RECEIPT_CONFIG_LOOKUP` has no overlap setting. Reading a receipt twice is harmless, because landing merges on `NS90_ID`. |
| Watermark advance | The landing orchestrator advances it after a successful landing run, as the framework does, not after Narvar acknowledges. This is safe because the send state (`Retry`, `Failed`, `Success`) is kept in ADW. |
| Failed records | They are retried from ADW (R-6), not by extracting them from NetSuite again. |
| Duplicates | A receipt that is extracted again merges on `NS90_ID`, and its prep row merges on `EXTERNAL_ID`. Receipts that Narvar has already acknowledged are `Suppressed`. |
| Test overrides | In `ITEM_RECEIPT_CONFIG_LOOKUP`, `IS_OVERRIDE_LAST_SUCCESS_DATETIME` is `true` with `OVERRIDDEN_LAST_SUCCESS_DATETIME` = 2026-11-09, and `IS_OVERRIDE_ADW_DATE_UPDATE_ENABLED` is `false`, so the watermark doesn't move. Turn the overrides off before go-live. |
| Re-sending one receipt by hand | Land it again, either by editing it in NetSuite or by overriding the watermark, or reset its prep row to `Ready to Sync`. It goes out with the same `call_reference_id`, because a receipt keeps its UUID for life. A receipt that Narvar has already accepted can't be sent again (Q12). If O-05 shows that a failed call also uses up the ID, neither can a receipt whose earlier call failed. |

---

## 4. Open questions

The IDD should carry these in 2.2.4 and 2.2.5. The “Ref” column gives the tracking ID used in the build log and BUILD.

| # | Question | Owner | Blocks | Ref |
|---|---|---|---|---|
| **Narvar access and behaviour** |  |  |  |  |
| O-01 | RMA Post Credentials for `hockey-monkey-us-staging`, then for each production store | MonkeySports (Narvar admin) | Every approval call; POC steps 1–7 | Q16 |
| O-02 | Add the `CONNECTION_CONFIG_LOOKUP` row `<store>.NVAR_POST` (`ACCESS_TOKEN` = the full `Authorization` value) once Narvar issues the credentials. Update BUILD step 4c.1 to read that row. | MHI | Every worker call | OIC-LOG D3, POC “Next” 3 |
| O-03 | Which read API key is current? The OIC lookup and the team's password vault hold different passwords for the same API user. Rotate the OIC copy, which was exposed during testing. | MHI and MonkeySports | INT1 reads | POC T6b |
| O-04 | The approval call's real success response (201 with no body?), and whether it carries an `X-Request-ID` header | MHI (POC step 3) | Response ID mapping | W-D5 |
| O-05 | What Narvar returns for a repeated `call_reference_id`, and whether it also ignores a retry after a failed call; two versions of the spec disagree. If it does, retries need a different ID scheme. Each receipt keeps one UUID for life (D-UUID), so this also decides whether a receipt corrected after a failed call can be sent again. | MHI (POC step 5) and Narvar | Retry design, Q12 | POC finding 7 |
| O-06 | Does Narvar accept a second approval for the same return under a new `call_reference_id`? This decides how multiple receipts per RMA work. | MHI (POC step 6) | O-19 | POC run sheet |
| O-07 | Does an approval refund right away (`process_refund`, `auto_approve`)? Run T2 only with the team's go-ahead, because it releases a refund in the Shopify staging store. | Team | Go-live | IDD gap 8 |
| O-08 | Does a mix of received and `not_received` lines put the return into Exception unless `remove_not_received_items` is sent? Do two entries for the same SKU work? Testing needs a staging return with 2 or more units. | MonkeySports (test return) and MHI | `not_received` design | IDD gap 6, Q22 |
| O-09 | Narvar's response to an unknown RMA and to an invalid status | MHI (POC steps 1–2) | Error mapping | POC |
| O-10 | The rate-limit window length, and the limit on the approval endpoint | MHI | Throttling | POC finding 4 |
| **NetSuite** |  |  |  |  |
| O-11 | Create the Narvar Disposition and Narvar Reject Reason line fields, then add them to the line query (R-2) | Michael Bottone, then MHI | Every receipt stays on Hold | N1, N2 |
| O-12 | Disposition values and their mapping to the 7 Narvar states. Is the disposition recorded on the Item Receipt line or on the RMA line? | Danny (MonkeySports) | Line status | Q11, Q7 |
| O-13 | Add the `rma_number is not null` filter to the header query once INT1 fills the field | MHI | Keeping non-Narvar receipts out of landing | N3 |
| O-14 | Is the write-back required, and into which fields? Which flag, if any, gates extraction: `custbody_ns90_int_load_flag`, a new Narvar Sync Status, or none (today)? The write-back must not re-arm landing (I-07). WB answers these and lists 6 questions of its own: approve option (b) and “Fail is final; set Ready to resend”; how to write Hold; the Sync Date/Time on failure; `X-Request-ID` as the Response ID; the 15-minute delay; and Michael's field IDs, role and scripts. | Thomas and MonkeySports | FR 10–11 | Q1b, Q1c, N4, B1, WB |
| O-15 | Which item field holds the Shopify SKU? `BUILTIN.DF(item)` isn't always the `MS…` code (item 7744). | MonkeySports and MHI | SKU match in Narvar | Q4 |
| O-16 | Is the Narvar return ID that INT1 puts in the RMA's `externalId` the same as the `rma_number`? | MHI (INT1) | None | Q1d |
| O-17 | A Hold caused by data on the RMA (RMA number, store) is only checked again when the Item Receipt is landed again, because editing the RMA doesn't change the receipt's last-modified date. Is landing it again by hand acceptable? | MHI | Recovering from Hold | LOG 24 Nov |
| **Business decisions** |  |  |  |  |
| O-18 | Post each receipt as it arrives, or only when the RMA is fully received? FR 1 and FR 6 conflict. | Thomas and MonkeySports | | Q8 |
| O-19 | Multiple receipts per RMA: the shortfall is calculated per receipt, so a line received on another receipt is sent as `not_received`. | Thomas | | Q9, IDD 2.2.5 |
| O-20 | RMAs or RMA lines with nothing received aren't sent today. Send them as `not_received`, or ignore them? | Thomas | | Q10, IDD 2.2.5 |
| O-21 | A receipt corrected in NetSuite after Narvar accepted it isn't sent again. Is that acceptable, or is a manual process needed? | Thomas | | Q12 |
| O-22 | Should INT2 skip RMAs that NetSuite already shows as refunded through Shopify and NewStore, to avoid a second refund? | Thomas and MonkeySports | | Q14 |
| O-23 | Confirm the shop domain format `<handle>.myshopify.com`, and the production handles | MonkeySports and Narvar | | Q17 |
| O-24 | Keep the INT2-only statuses `Hold` (prep) and `Suppressed` (land), or use framework values (`Failed` or `Success`, with the reason in the message)? | Team lead | | Q28, Q29 |
| O-25 | Retry rule: keep the hard-coded 5 attempts with no next-day restart, or use the framework's `SHP_NS_LOOKUP_RETRY` table and the appendix's “up to five times per day”? | Team lead | | Q27, Q30 |
| O-26 | These IDD 2.2.5 questions are still open: SLA and schedule; whether rejected lines need a NetSuite approval; a reconciliation report; closing RMA lines without a receipt; RMAs past the return window; sending the reject reason as a shipment_status note. | Thomas | | IDD 2.2.5 |
| **Framework and build** |  |  |  |  |
| O-27 | Reset the dependent-integration row to `Ready` at the start of every run. Without it, the second run lands headers but no lines. | MHI | Repeat runs | L2, Q23 |
| O-28 | The generic header land starts the line step before it inserts the header, which risks `ORA-02291`. Fix the shared v06, or accept reruns? | Team lead | | Q24 |
| O-29 | Confirm that one landing target (`monkey-sports-sbx.ADW`) for all stores, with routing per record by store, is final | Team lead | Multiple stores | Q26 |
| O-30 | Before go-live: schedule the orchestrator (every 15 minutes is proposed); turn off the overrides in `ITEM_RECEIPT_CONFIG_LOOKUP`; raise `BATCH_OPTIONS_LOOKUP` from its test values; remove the test data (the line status set by hand, test RMA values); drop the unused `NS_LAND_ITEM_RECEIPT` tables and land clones | MHI | Go-live | L4, C1, C2 |
| O-31 | Which `ADD_TO_JOB_AUDIT` version should the INT2 integrations call? The build log of 26 Nov read INT1's export as 01.00.0001; OIC-LOG (30 Nov) found INT1 calling 01.00.0000. | MHI | Job audit | Q25 |

**Closed by the build or the POC.** Remove these from the open lists:

- Landing in the shared transaction tables, extraction by SuiteQL, and the watermark table `NS90_EXECUTION_DATA`.
- The prep schema name `NS90_NVAR_PREPARED`, and the prep table names.
- Q3: the store field ID, type and values.
- Q13: routing by store, not by subsidiary or location.
- Q18: staging returns are available (S1). None of them matches a NetSuite test RMA, so Narvar return 77KWNE5 is kept for the end-to-end test, with a NetSuite RMA built for it by hand (team decision, 30 Nov).
- Q21: `szero.narvar.com` serves the timeline call.
- W-D1: a batch can mix stores, because credentials are read per record.
- Where OIC stores the RMA Post Credentials: row `<store>.NVAR_POST` (OIC-LOG D3).
- The OIC project for the send integrations: the new `MS_DEV-NS90_ADW2NVAR` (OIC-LOG D1).
