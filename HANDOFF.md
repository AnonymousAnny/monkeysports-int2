# MonkeySports: INT2 handoff (read this first)

**Last updated:** 1 Dec 2026, about 22:50 IST: release 1.0 done and tested end to end (§6), by the Claude Code session that coordinates INT2.
**Rule for every session:** read this file at the start. Before you finish, update §6 *Current state*, §8 *Next steps* and §10 *Decisions*.

---

## 1. Objective: what we are building and why

- **Client:** MonkeySports, a Myers-Holum project. The user is the Myers-Holum OIC developer building it. They want speed, step-by-step work, short answers, and they use SQL Developer.
- **INT2: NetSuite RMA Item Receipt → Narvar Return Approval** (IDD v0.3 §2.2).
  - When the warehouse receives a returned item in NetSuite, it creates an *Item Receipt* from a *Return Authorization (RMA)*.
  - INT2 tells Narvar the outcome for each item: `approved`, `approved_no_restock`, `rejected`, `not_received`, `exception`, `invalid_item` or `claim`.
  - Narvar then releases the Shopify refund, or doesn't. This replaces approving returns by hand in Narvar.
- **INT1** is the other direction: Narvar return → NetSuite RMA. **It is not ours.** Another team member built it, and it was still in testing on 30 Nov. Its OIC runs are under OIC user `gaurav.bajpai` in the ADW job audit. It created NetSuite RA 82680 (MXGDGNY), and 3 of its 4 RA prep rows are in Error. **INT2 depends on INT1:** INT2 reads the Narvar RMA number and store from the RMAs INT1 creates (`custbody_mhi_ms_narvar_rma_number`, `custbody_mhi_ms_narvar_store`), and INT1's owner set those fields up on 30 Nov. We changed nothing in INT1; §6 says exactly what we did with it.
- **Framework: NS90**, which runs on OIC and Oracle ADW.
  - Flow: source → OIC landing → ADW *land* tables → PL/SQL *prep* package → ADW *prep* tables → OIC send orchestrator and workers → target API.
  - Supporting pieces: lookups, a job audit, and a watermark.
- **Why the templates:** INT2 reuses proven NS90 patterns.
  - Landing and prep come from Stussy's `NS2LOOP` item-receipt flow.
  - The send (worker) pattern comes from Stussy's `ADW2BKMN` RMA orchestrator/worker pair.
  - Reference bugs in those templates were found and are *not* copied.

## 2. Flow and objects

```
NetSuite sandbox 5318183-sb1 (ItemRcpt created from RtnAuth)
  └─ OIC NS2NVAR_ItemReceipt_Orchestrator            [project MS_DEV-NS90_NS2ADW]
       SuiteQL from QUERY_CONFIG_LOOKUP "monkey-sports-sbx.ADW|GetItemReceipts"
       → NS_Extract_to_Land_ADW_Transaction (v06)   → ADW NS90_NS_LANDING.NS_LAND_TRANSACTION       (RECORDTYPE 'itemreceipt')
       → common NETSUITE_DEPENDEN_INTEGRAT_ORCHE    → ADW NS90_NS_LANDING.NS_LAND_TRANSACTION_LINE  (driven by row
         in NS90_GN_STAGING.GN_LOOKUP_DEPENDENT_INTEGRATIONS: ItemReceipt → ItemReceiptLine)
  └─ OIC NS_Prepare_ADW_for_NVAR_ItemReceipt         [MS_DEV-NS90_NS2ADW]
       → NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.NS_TRANSFORM_ITEMRECEIPT_DATA
       → ADW NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT / _LINE   (status Ready to Sync | Hold | Suppressed | ...)
  └─ OIC ADW_Send_for_NVAR_ItemReceipt_Orchestrator + _Worker   [new project MS_DEV-NS90_ADW2NVAR]
       → NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG (ASSIGN_BATCHES, RETURN_NVAR_ITEM_RECEIPT_DATA,
         UPDATE_BATCH_STATUS, UPDATE_BATCH_STATUS_EXCEPTION, GET_ELIGIBLE_COUNT)
       → Narvar POST https://szero.narvar.com/merchant/returns/approval   (Basic auth + X-Narvar-Shop-Domain)
  └─ Write-back of the result to the NetSuite item receipt: designed, not built (decision Q1c)
```

## 3. Environments and access (how Claude works here)

| System | Facts |
|---|---|
| **ADW** (MHI ADW) | DB `G22673CC0C08B7A_OAX9588330945`, us-chicago-1, 26ai. The DB time zone is UTC; SQLcl and SQL Developer sessions run in Asia/Calcutta. User's SQL Developer connection: "MHI ADW" (ADMIN, wallet `C:\Users\manir\Documents\MHI Wallets\wallet_nsaw.zip`, service `oax9588330945_medium`). **Claude runs SQL** with standalone SQLcl 26.3.1 at `C:\oracle\sqlcl` and the saved connection **`mhi_adw`**; the user typed the password into their own SQLcl store. Use **`& E:\MonkeySports\INT2\adw\run_sql.ps1 <file.sql>`**. SQLcl needs piped stdin, otherwise you get "Incorrect function". |
| **OIC** | Design: `https://design.integration.us-chicago-1.ocp.oraclecloud.com/?root=project&integrationInstance=ns90-integrate-ms-dev-oic-axpt2edyuchy-or`. Projects: `MS_DEV-NS90_NS2ADW` (INT2 landing and prep), `MS_DEV-NS90_ADW2NVAR` (INT2 send, new 30 Nov), `MS_DEV-NS90_COMMON` (connections, `CONNECTION_CONFIG_LOOKUP`), `MS_DEV-NS90_NVAR2ADW` / `MS_DEV-NS90_ADW2NS` (INT1). The user is signed in through Chrome; Claude drives it with the Claude in Chrome tools, in its own tabs. |
| **Narvar** staging | Store `hockey-monkey-us-staging`. Base URL `https://szero.narvar.com`, header `X-Narvar-Shop-Domain: hockey-monkey-us-staging.myshopify.com`. The **read** token is in OIC `MS_DEV-NS90_COMMON` → `CONNECTION_CONFIG_LOOKUP`, row `hockey-monkey-us-staging.NVAR` (`ACCESS_TOKEN`, an 84-character value that already includes `Basic `; connection name `MS_NVAR_HMUS_STG`). **Approvals need separate RMA Post Credentials** (Narvar admin → Settings → Advanced → RMA Post Credentials). The team says the lookup token works, but both credentials we have (OIC token, Bitwarden login) work **only for reads**: they get 401 on approvals, on a real return too (T1, 30 Nov). On return records the store is `retailer_name` `hockey-monkey-us-staging`, moniker `hockey-monkey-staging`. Planned OIC location: a `CONNECTION_CONFIG_LOOKUP` row `hockey-monkey-us-staging.NVAR_POST`. |
| **Narvar POC tool** | `INT2\narvar-poc\narvar_poc.ps1`. Tokens are DPAPI-encrypted for the Windows user in `%LOCALAPPDATA%\int2-narvar` (`access_token.dpapi` = OIC read token, `rma_post_token.dpapi` = currently the Bitwarden login, which also gets 401). Raw responses are saved in `...\responses` and every call is logged in `calls.log`. Commands: `-Save`, `-SavePost`, `-Forget`, `-Call S1|R|T0|POST|FIND`, `-UsePostCred`, `-UseReadCred`, `-ShopDomainOverride <value>` (tests a different shop header). Postman web works only if the value is pasted straight into the environment variable. Secrets in its Local Vault never reach the Cloud Agent, so the header goes out empty. That's how P-S1/P-T1 were run on 30 Nov. |
| **NetSuite** sandbox | Account 5318183-sb1, "Monkeysports, Inc. SB1", Administrator role. The user signs in with 2FA, and only in a tab Claude controls. Don't navigate while a login is completing. **No new test orders or RMAs may be created.** |
| **Bitwarden** | Item "Narvar API Key hockey-monkey-us-staging". It is a valid read key (same username as the OIC token, different password) and also gets 401 on approvals. |

## 4. Standing rules (from the user)

1. **Existing OIC integration needs a change → create a new version (01.00.0000 → 01.00.0001) and change that. Never edit the existing version.** Activating it is the user's call.
2. Never type, reveal or store tokens, passwords or 2FA codes. The user types them into masked prompts, as with `narvar_poc.ps1 -Save` and SQLcl `conn -save`.
3. Ask before: DDL or DML on real data, activating or running integrations, deleting anything, and changing shared connections or lookups.
4. No new NetSuite test orders or RMAs; use the existing records.
5. When a recommendation matters, review it with independent agents (workflows) first. Report outcomes plainly.

## 5. Templates and reference bugs (don't copy these)

The Stussy BKMN worker and orchestrator have these bugs:
- `workerId` is mapped from the whole worker list instead of the for-each variable.
- The success map takes `EXTERNAL_ID` from the whole page.
- The global `ADWStatus` list is never cleared.
- Only HTTP 201 counts as success.
- The error steps call the wrong packages (`PREP_TO_BKMN_ASN_PKG`, `PREP_TO_NRI_ORDER_PREVIEW_PKG`).
- `getSuccessCount` counts the wrong table.

The Stussy `NS2LOOP` landing orchestrator, which INT2's landing orchestrator was cloned from, has two more:
- no dependent-row reset;
- its line poll is switched off.

See `INT2_Narvar_Worker_Build_Steps.md` and `L2_Fix_Dependent_Row_Reset.md`.

## 6. Current state (1 Dec 2026, about 22:50 IST)

**Release 1.0 is built and tested from landing through Narvar. Go-live waits on NetSuite's disposition fields (N1/N2).** The detailed day log is in §8 (items 4–7b); the OIC detail is in `INT2\docs\OIC_BUILD_LOG.md`. The previous §6 text is saved in `INT2\docs\rollback\HANDOFF_section6_before_2026-12-01.md`.

| Area | State |
|---|---|
| OIC integrations (release 1.0) | Each has one version, **01.00.0000**, ACTIVATED with **Audit** tracing (the user's rule).<br>• `NS2NVAR_ItemReceipt_Orchestrator` (landing) and `NS_Prepare_ADW_for_NVAR_ItemReceipt` (prep), in MS_DEV-NS90_NS2ADW. The landing schedule is **not started**.<br>• `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` (Public) and `ADW_Send_for_NVAR_ItemReceipt_Worker`, in MS_DEV-NS90_ADW2NVAR.<br>• The worker reads the store's `<store>.NVAR` row from COMMON `CONNECTION_CONFIG_LOOKUP` and posts through INT2's own connection **`NARVAR_APPROVAL_REST`** (no security policy; it sends its own `Authorization` header). INT1's `NARVAR_RMA_REST` is untouched. |
| ADW | Prep package (UUIDv5 `call_reference_id`, 21/21 tests) and send package (35/35 self-test) are VALID. The unused `NS_LAND_ITEM_RECEIPT/_LINE` tables are dropped (recycle bin). 8 prep rows, all `Hold` (no disposition yet), eligible to send = 0. |
| Tests passed (1 Dec) | • Landing tests 1 and 2.<br>• Release 1.0 landing run R1.<br>• Narvar calls from OIC: 404 on a made-up RMA; XN8L8BX reject → 200; a repeat with the same ID → 200, ignored.<br>• End-to-end send (77KWNE5 → 200, rejected, no refund).<br>• **E2E-2 on release 1.0: prep → orchestrator → worker → Narvar, 200.**<br>Evidence: `INT2\adw\tests\results\` (T1, T2, R1, E2E, E2E2). |
| Cleaned up | The test integration and its connection, the INT1 orchestrator copy, the ZZ_TO_DELETE project, the land clone, and the unused tables. Backups: the user's CARs plus read-only extracts in `INT2\docs\rollback\`. |
| Repository | Private GitHub repo **https://github.com/AnonymousAnny/monkeysports-int2** (branch `main`, first push 1 Dec). The agent entry point is `AGENTS.md`; lessons are in `INT2/docs/AGENT_LESSONS.md`. `.gitignore` excludes CARs, flow logs, `reference/` and `INT2/docs/rollback/` (credentials and client material). Commit and push HANDOFF updates at the end of each session. |
| Deck | `INT2\docs\INT2_Flow_Overview.pptx`, 19 slides, including test evidence. It's written for an outside reader: no HANDOFF or build-process detail. |
| Not done / waiting | **N1/N2 NetSuite line fields** (blocker), the disposition mapping, failure-path tests, the other stores' credential rows, Q1c write-back, Q26 and Q28–Q30. Go-live settings: test override off, 15-minute schedule on, retire landing logger `lg2` (it logs the NetSuite token), production tracing level. INT1's owner removes the TEMP 'approved' eligibility status. Local clean-up done on 1 Dec: `narvar_poc.ps1 -Forget` (token files gone), the responses folder deleted, and the Postman token cleared by the user. |

## 7. Test data and POC targets

| Item | Detail |
|---|---|
| NetSuite test receipts | IR0000107 (RMA0000047, order HMUS-1090, MS1499201 ×1), IR0000108 (RMA0000048), IR0000112/114/115 (orders HMUS-1111/1112/1113, MS2382963 / MS2382941), IR0000120 (MS1499200). Internal IDs 29804, 30306, 31753, 31854, 31855, 34607. **Narvar staging has no returns for these orders.** |
| Narvar staging returns | 20 in total (orders #1074–#1157 and HMUS-1165). The approved ones: KPDNXDM, E5PGBNQ, MXGDGNY, 57AMDMP, NWGLKXX. |
| POC approval targets | **XN8L8BX** (initiated, MS2382461): T1 reject (sent 30 Nov: 401 four times, including Postman; the return is unchanged), then T5 and T5c. The T1 and T5 bodies now carry the v5 ID `83719389-96cb-5933-b707-195570445609`, and T5c carries `2ef25803-17a7-5ff7-81bd-6aae96b132ab`, so a successful retry also proves Narvar accepts v5. **ALANXYA** (on its way, MS2382447): T2 approve, releases a refund, **team OK first**. Fake RMAs: T6b and T7. The bodies are in `INT2\narvar-poc\poc-bodies\`. |
| Reserved | **77KWNE5** (delivered_to_retailer, MS2382461) is for the end-to-end send test only. |

## 8. Next steps (in order)

**Resumed on 1 Dec at about 04:50 IST**, after the user's usage limit reset. The user's priority is **INT2 first**. Status:
1. **OIC session** (`local_c36e7ea5-…`): it stopped on a spend limit at about 02:00 IST, before it read the pause request. Its state check found nothing locked or unsaved.
   - Worker 01.00.0001: W2, W1 and W4 saved.
   - Orchestrator 01.00.0001: Public scope and O2 saved; O1 is next.
   - At about 05:05 IST it was blocked because Claude in Chrome was disconnected. The user reconnected it, and the OIC session was told to resume its queue; it messages Claude and waits for the "go" before T1.
   - Still to do, in order: O1, verifying both new versions, the prep audit fix, activating prep 01.00.0001, L3 in landing 01.00.0001, activating landing 01.00.0001, and the L2 test after Claude's "go".
2. **UUID change:** compiled and tested 21/21 (§6). The reviewers' follow-ups are done and reviewed:
   - the E2E script (§6);
   - the rule never to send a prep payload by hand;
   - new v5 IDs in the T1/T5/T5c bodies;
   - the stale lines in the build steps, POC results, IDD/FLM corrections and DDL file.

   The L2 doc has a new check, T2b, that the re-prep writes the UUIDs.
3. **Before the L2 "go":** take the P0 baseline and confirm the eligible-to-send count is 0. Script: `INT2\adw\tests\L2_P0_BASELINE.sql` (read-only; P0, E0 eligible count, S0 prep status, B, D). It can be re-run after T1 and T2. The first run on 1 Dec showed:
   - P0: 1 row, `Success`, active.
   - E0: 0 eligible.
   - S0: all 6 prep headers on `Hold`.
   - B: the last landing was the 24 Nov run `puhNtefNEfG_bvHglGCnEA` (6 headers, 14 lines).
   - D: no changes.

   Re-run it right before the go.
4. **T1 ran on 1 Dec at 13:33 IST** (run `vOCzwe1dEfG_bvHglGCnEA`).
   - **Landing (L2): passed.** The reset came before landing, then Ready → Processing → Success. 15.8 s wait, and 6 headers + 14 lines under the new run ID.
   - **Prep 01.00.0001: failed** at TransformData, which still calls Stussy's `NS2LOOP_LAND_TO_PREP_ITEMRECEIPT_PKG` (missing in ADW). The build log's "unchanged, checked" was wrong. Prep 01.00.0000 has the same defect: never activate it.
   - Nothing was sent, and the prep rows are unchanged.
   - 2 extra receipts landed (IR0000084, IR0000127). All 8 land headers wait as `Ready to Sync` and will go to `Hold`.
   - Details: `L2_Fix_Dependent_Row_Reset.md` → Results.
   - **Next:**
     - **Prep 01.00.0002 is built** (1 Dec), with TransformData re-pointed to NS2NVAR, saved without errors. Every ADW binding was confirmed in View mode.
     - **Activation is blocked** until the user says yes directly in the OIC session. Its permission check refused the user's "Activate, then T2" when it arrived relayed from this session.
     - **Done (1 Dec, 14:53 IST):**
       - The user approved in the OIC session, and prep 01.00.0002 was activated.
       - **T2 passed:** 15.8 s wait, 6 + 14 landed, prep Success, all 8 on Hold, nothing sent.
       - **T2b passed:** all 8 prep rows carry their UUIDv5.
       - **L2 is accepted.** See the L2 doc → Results.
   - **Send-side bindings confirmed (1 Dec, View mode, OIC session):** all 6 ADW steps of the active send orchestrator and worker 1.0.0 call `NS90_NVAR_PREPARED` objects, none of INT1's.
     - Prep 01.00.0002: TransformData → `NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.NS_TRANSFORM_ITEMRECEIPT_DATA`; GetEligibleCount → `PREP_TO_NVAR_ITEM_RECEIPT_PKG.GET_ELIGIBLE_COUNT`; GetLandRecordCount → a SQL count on `NS_LAND_TRANSACTION`.
     - Build log entry C17.
5. **Narvar approval proven from OIC (1 Dec, 14:31–14:40 IST)**, through `TEST_NVAR_Return_Approval_POST`. Log: `INT2\docs\OIC_TEST_POST_BUILD_LOG.md` §5.
   - **T6b** (made-up RMA): **404** `{"status":"exception","errors":"Unable to find RMA"}`. Authentication passed from OIC.
   - **T1 on the real return XN8L8BX**: the user asked for "a real test with real RMA and SKU", chose reject `MS2382461` ×1, and confirmed INT1's owner knew ("Yes, they know").
     - Result: **HTTP 200**, `X-Request-ID` `0b412b6b-8690-443d-ae40-eae269cd7ba0`.
     - Narvar read-back: `initiated` → **`rejected`** at 09:09:51 UTC, `refund_issued` false. XN8L8BX is no longer eligible for INT1.
   - **What this proves:**
     - The `hockey-monkey-us-staging.NVAR` token (the one INT1 uses) **is accepted for approvals from OIC**. The 30 Nov 401s were the IP whitelist.
     - Success is **200** (the spec says 201), with `X-Request-ID`.
     - The UUIDv5 `call_reference_id` is accepted. An `initiated` return can be approved or rejected.
   - **Decisions this opens (the user's):**
     - **D3:** the worker reads `<store>.NVAR_POST`, which doesn't exist. Either add that row with the same value (the lookup is locked by INT1's owner), or build a new worker version that reads `.NVAR`.
     - **`NARVAR_RMA_REST`:** the ADW2NVAR override reports `BASIC_AUTH` (COMMON: `NONE`) while the worker sends its own `Authorization` header. Check that path before the first INT2 send. The test used its own no-security connection.
   - **Debug tracing** is on for the test integration (the user's choice). Its 5 instances hold the token in the activity stream until OIC resets Debug after 24 h. Setting Production, deactivating or purging is the user's call.
   - **Repeat T1 (covers T5), 1 Dec.** Run on trimmed test version 01.00.0001, activated with **Audit** tracing at the user's request; 01.00.0000 is now deactivated.
     - The same `call_reference_id` got **200** (`X-Request-ID` `c0c36122-39b4-425e-b786-88e20388a6b5`), and Narvar's timeline is unchanged: a duplicate is accepted and ignored.
     - Audit keeps that instance's payload, including the `Authorization` header, for 8 days. The user plans to delete the test integration later.
   - Left on the run sheet, each needing its own yes:
     - T5 and T5c (duplicate behaviour) on XN8L8BX, now `rejected`;
     - T2 (approve ALANXYA) releases a refund, so the team and INT1's owner come first.
6. **POST test integration (1 Dec).** Built by `nvar-post-test`: connection `NARVAR_APPROVAL_TEST`, integration `TEST_NVAR_Return_Approval_POST`, log `INT2\docs\OIC_TEST_POST_BUILD_LOG.md`.
   - The user told that session: "activate it with Debug tracing and test". It is doing that.
   - Claude asked it:
     - never to open payload or header events (Debug stores PostApproval's request, including the `Authorization` header);
     - to keep to the dry run and made-up RMAs (T6b, T7) unless the user says yes to a real return;
     - to suggest Production tracing or deactivation afterwards.
6. **Send-safety check for T1/T2 (1 Dec, read-only):** with L3 in place, T1 and T2 run prep, and prep calls the send orchestrator when something is eligible. Worker and orchestrator 01.00.0000 are active, so a send would reach Narvar. Nothing can become eligible:
   - The live line query in `GN_LOOKUP_DEPENDENT_INTEGRATIONS` (ItemReceiptLine, 01.00.0001) has no disposition or reject-reason alias (N1/N2 pending).
   - No `GN_LOOKUP_CUSTOM_ATTRIBUTES` row maps one.
   - **Correction from the independent review:** the landing copies **every** non-null `custcol_*` field from `tl.*` into `CUSTOM_ATTRIBUTES`, not only the aliases (e.g. `custcol_wrm_claimitem` lands). So the real guard is that no NetSuite transaction-line field has script ID `custcol_nvar_disposition` with a recognised value.
     - That's very unlikely: MonkeySports' own fields use `custcol_mhi_ms_*`, and 0 landed lines of any type carry that key.
     - It can't be checked from ADW. The user can confirm it in NetSuite (read-only).
   - So every received line gets a NULL status, every receipt goes to `Hold`, `GET_ELIGIBLE_COUNT` = 0, and prep skips the send. As a second line of defence, the active worker 01.00.0000 throws `NVAR_NO_CREDENTIALS` before any POST while no `<store>.NVAR_POST` row exists.
   - **Re-check this before running landing** whenever N1/N2 are added, or a NetSuite line field named `custcol_nvar_disposition` appears.
   - Both reviews (1 Dec, 13:07–13:30 IST) are recorded in workflow `wf_eb8046f8-7fd`.
     - Send path: safe.
     - Shared-write blast radius: safe. The reset matches exactly 1 of the 4 dependent rows; the other 3 are INT1 owner's NS2MS rows. The watermark isn't written while the override flags are on.
     - The read-only post-run check is `INT2\adw\tests\L2_POSTRUN_BLAST_RADIUS.sql` (X1–X5: dependent-row versions, audit rows per driver, land rows per key domain, watermark, eligible).
   - The override window is open-ended from 9 Nov, so a run can also land newer receipts against any RA, including INT1's. They would only reach `Hold`. Query B2 in the baseline script lists them.

Background:
- The INT1 audit finished on 1 Dec. Its core answer held: we changed nothing in INT1. Its corrections are in §1, §6, §8 and §10.
- The INT1 lookup edits at about 15:34 IST on 30 Nov were **not the user's** (their answer: "No, not me"). Those edits were 5 `STORE_NAME` rows in `NS90_NVAR_STAGING.NVAR_RETURN_STATIC_LOOKUP` and a `GN_LOOKUP_CUSTOM_ATTRIBUTES` change. ADW can't name the client. The only other SQL Developer connected then was INT1's owner's, and none of our sessions was connected.
- **Tell INT1's owner** (the user's call; Claude can draft the note):
  - their Narvar token was pasted into chat, used in Postman web and used for 5 approval attempts (all 401);
  - two copies of their send orchestrator sit in our projects under their identifier;
  - the planned `NARVAR_RMA_REST` change (§8.6);
  - the `JOB_AUDIT_LOOKUP` identifier-vs-name bug in their send integrations (OIC log, worker "Start" row);
  - the TEMP `approved` row has to go before INT2 is live (§8.7);
  - our POC writes target returns they have landed (§8.2).

0. **New on 1 Dec (the user):** Narvar's merchant POST API only accepts calls from whitelisted **OIC outbound IPs**. Postman and this PC can't send approvals, so approval tests and the end-to-end test run from OIC only. GET reads work from anywhere.
   - So the 30 Nov 401s (all sent from the PC or Postman) were most likely the IP whitelist, not the credential.
   - The existing `hockey-monkey-us-staging.NVAR` token (its NOTES say "RMA Post Credentials") may work from OIC. Test it from OIC (T6b first) before asking for new credentials in item 1.
   - **Test integration:** `TEST_NVAR_Return_Approval_POST`, with its own connection `NARVAR_APPROVAL_TEST` (No Security Policy), in `MS_DEV-NS90_ADW2NVAR`.
     - It's being built by session `nvar-post-test`, with log `INT2\docs\OIC_TEST_POST_BUILD_LOG.md`.
     - It reads the `Authorization` value from COMMON `CONNECTION_CONFIG_LOOKUP` at runtime (row given in the request; read-only) and has a dry-run mode.
     - It is built, not active and not run. Activating it, and each POST, needs the user's yes.
   - If the `.NVAR` token works from OIC, the `<store>.NVAR_POST` row (D3) may be unnecessary: the worker could read `.NVAR`, as INT1 does. That's the user's decision.
   - A dedicated INT2 connection without a security policy would also remove the `NARVAR_RMA_REST` dependency on INT1 (item 3).
1. **User / team:** get a credential that Narvar accepts for approvals. The 30 Nov tests (PC/Postman) didn't prove the current ones fail; see item 0.
   - In the Narvar Return & Exchange admin for `hockey-monkey-us-staging` → Settings → Advanced → RMA Post Credentials, compare the username with the OIC token's and Bitwarden's (usernames only). A different username is the missing credential. The same username means it should be regenerated. **Regenerating can break INT1:** INT1's lookup NOTES say its `.NVAR` token is these credentials, so do it with INT1's owner and update INT1's row at the same time.
   - If a fresh credential still gets 401, ask Narvar support to enable approvals. Quote moniker `hockey-monkey-staging` and the T1 `X-Request-ID`s (in the POC results).

   Then:
   - Add the OIC lookup row `hockey-monkey-us-staging.NVAR_POST` (`ACCESS_TOKEN` = `Basic …`). **Blocked:** COMMON's `CONNECTION_CONFIG_LOOKUP` has been locked by INT1's owner (`gaurav.bajpai`) since 24 Nov. They, or an OIC admin, must release the lock first.
   - Locally, run `narvar_poc.ps1 -SavePost` and paste them at the masked prompt.
2. **POC approvals** (Claude, one call at a time, each confirmed; **from OIC only**, through `TEST_NVAR_Return_Approval_POST`, item 0):
   - Dry run, then T6b, then T7.
   - T1 on XN8L8BX with its new v5 ID (already in the T1 and T5 bodies), then `R` / `T0` read-backs.
   - T5, then T5c.
   - Record the success code, response headers, error format and duplicate behaviour in `INT2_Narvar_POC_Results.md`, and settle W-D5. T2 only after the team **and INT1's owner** say yes.
   - **INT1 caution, for every Narvar write:** all the POC targets (XN8L8BX, ALANXYA, 77KWNE5) are returns INT1 has landed. INT1's lookup in `NS90_NVAR_STAGING.NVAR_RETURN_STATIC_LOOKUP` now counts `initiated` (id 115, since 30 Nov) and `approved` (TEMP row id 117) as eligible. A write that leaves a return in one of those statuses can make INT1's next run try to create a NetSuite RA. Today their sales orders aren't landed, so INT1 would most likely stop at Lookup Failed. Still, tell INT1's owner before each write.
3. **OIC:** all four integrations are built (see §6).
   - Review the verification under "Still open" in `OIC_BUILD_LOG.md`, including the critic's result when it arrives.
   - **The user decides:**
     - **Approved on 1 Dec** ("Yes, build them"): the OIC session is building new versions 01.00.0001 of the worker and orchestrator, with fixes W2, W1, W4, O1 and O2. They are not to be activated without the user. W3 (needs package DDL) and W5 (a URL check) aren't included;
     - **Approved on 1 Dec:** the prep audit status fix (log item 6), activating prep 01.00.0001 and landing 01.00.0001, L3, and the L2 test. They're queued for the OIC session (see the Paused block above).
   - L3 (landing calls prep): re-enable only `InvokeLandtoPrep`, gated on `jobStatus = 'Success'` (build spec §6). The prep must be active first. Decide whether it goes into landing 01.00.0001 before activation, or into a 01.00.0002.
   - **Before L3 and before any send:** turn off the `ITEM_RECEIPT_CONFIG_LOOKUP` override flags, or don't schedule landing (finding C1).
   - **Don't run the chain** until two things are true:
     - The `<store>.NVAR_POST` rows exist. Without them, every record goes to `Failed`.
     - `NARVAR_RMA_REST` is settled. Its Basic Auth can clash with the worker's own `Authorization` header, and INT1 shares the connection, so agree the change with INT1's owner.
4. **L2 test runs** (the user runs the landing orchestrator; Claude runs ADW queries P0/B/D from the L2 doc). Two consecutive runs must each land 6 headers **and 14 lines**.
5. **End-to-end send test:** run `E2E_TEST_SETUP_77KWNE5.sql` (ask first), run the send orchestrator, check the prep row and the Narvar read-back, then restore. 77KWNE5 is a return INT1 has landed, so tell INT1's owner first (§8.2).
6. **Open decisions:**
   - Q1c: write-back (see `INT2_Writeback_Design.md`).
   - Q28–Q30: Hold / Suppressed / retry rules.
   - Disposition → Narvar status mapping (Danny's list).
   - N1/N2: disposition and reject-reason line fields (Michael).
   - N3: header filter on Narvar RMA number.
   - Q26: multiple stores.
   - **D-UUID: decided on 1 Dec** (user approved). `call_reference_id` is a deterministic UUIDv5 per receipt (§6 prep row, §10). Compiled and tested 21/21 on 1 Dec; T2b in the L2 test is its first live check.
   - `NARVAR_RMA_REST` security policy change (build step 1). **INT1 uses this connection:** INT1's `NARVAR_RMA_REST` in NVAR2ADW is an override of COMMON's, and INT1's extract calls it (live OIC reads, 30 Nov). So it's INT1's owner's decision too, and re-testing INT1 afterwards means running INT1, which is theirs to do. Until it's settled, the connection's Basic Auth can clash with the worker's own `Authorization` header.
6b. **End-to-end send test PASSED (1 Dec, 15:57 UTC / 21:27 IST).**
   - **Setup:**
     - The user confirmed that INT1's owner knew ("Yes, they know").
     - Worker and orchestrator 01.00.0001 were activated on the user's yes, with the `.NVAR` row and own connection `NARVAR_APPROVAL_REST`.
     - Per the user's Audit rule, worker 0001, orchestrator 0001, prep 0002 and landing 0001 were switched to Audit tracing.
     - `E2E_TEST_SETUP_77KWNE5.sql` (rejected) passed 5/5 checks, READY, with 1 eligible row.
   - **Run:** the orchestrator was invoked directly once.
     - Orchestrator `8dhmve2fEfG-zlMBGiohbQ` and worker `8osUeO2fEfGO7MOnEV7MIg` both COMPLETED; PostReturnApproval succeeded.
   - **ADW:**
     - Row 3 is `Success`: response `HTTP 200 OK; X-Request-ID 67121857-d28f-490f-af9b-effbf8dbd801`, 0 retries.
     - Both send jobs are audited Success, 1/1; nothing else is eligible.
   - **Narvar:** 77KWNE5 is `rejected` and `refund_issued` False; the timeline gained a `rejected` entry.
   - **Restored** with the script's restore block: row 3 is back to `Hold` with UUID `ba67d5fc-…`, which Narvar has now used, and line MS1499201 has an empty status.
   - Evidence is in `INT2\adw\tests\results\E2E_*`. The raw Narvar response stays only in the POC tool folder (customer data).
   - **Open:** prep 01.00.0002 pins its orchestrator call to version `01.00.0000` (now inactive), OIC log item 15. The prep → send chain works again after the 1.0 release renumbers, or once it's fixed.
7b. **RELEASE 1.0 DONE (1 Dec, evening).**
   - **Versions:** landing, prep, send orchestrator (Public) and worker each have exactly one version, **01.00.0000**, ACTIVATED with **Audit**. Same identifiers; the landing schedule is CANCELLED. Method and checks are in `OIC_BUILD_LOG.md` → "Release 1.0".
   - **Open item 15 closed:** prep's InvokeBatches resolves to the orchestrator.
   - **Deleted:**
     - land clone NS_EXTRA_TO_LAND_ADW_ITEMR;
     - the INT1 orchestrator copy in ADW2NVAR;
     - TEST_NVAR_Return_Approval_POST and connection NARVAR_APPROVAL_TEST;
     - project ZZ_TO_DELETE;
     - ADW tables NS90_NS_LANDING.NS_LAND_ITEM_RECEIPT / _LINE (empty; dropped without PURGE, so they're in the recycle bin).
   - **Untouched:** INT1, COMMON, TEMP_RMA, NARVAR_RMA_REST, NS2MS/InRiver.
   - **Backups:** the user's CARs, plus read-only extracts with `SHA256_index.txt`, in `INT2\docs\rollback\`.
   - **Landing run R1 on release 1.0 PASSED (1 Dec, 16:28 UTC):** user's yes in the OIC session; landing `MDhuUu2kEfGcpusWuuQ_iQ`.
     - Headers 8/8 and lines 16/16 landed, with the 6 test receipts at 6 + 14.
     - The landing waited 15.6 s for the lines, and the lines landed before prep. Prep `O-qCeu2kEfG-zlMBGiohbQ` Success, 8/8.
     - GetEligibleCount ran and InvokeBatches didn't. Nothing was sent: no new send audit rows; the 2 existing ones are from the 15:57 end-to-end test.
     - All 8 prep rows on Hold with their UUIDv5 (8/8 PASS); watermark 0.
     - Evidence: `INT2\adw\tests\results\R1_*`.
     - **The full 1.0 chain is proven:** landing → prep → eligibility check (send path proven separately by the end-to-end test).
   - **E2E-2 on release 1.0 PASSED (1 Dec, 17:05 UTC / 22:35 IST):** the user's yes in the OIC session; same ADW setup on 77KWNE5 (rejected).
     - Prep 1.0 `anptXe2pEfG-zlMBGiohbQ` was run directly. GetEligibleCount = 1 → InvokeBatches → orchestrator 1.0 → worker 1.0 (process `a0i5Te2pEfG7ywO8occTIw`) → PostReturnApproval OK.
     - ADW row 3 is `Success` with `HTTP 200 OK; X-Request-ID 8a8808c0-cbce-473c-affd-6c5e42d48fe3`, and the send jobs are audited Success 1/1.
     - Narvar is unchanged: the same call_reference_id was ignored, and there is still one `rejected` timeline entry.
     - The row was restored to Hold afterwards. Evidence: `INT2\adw\tests\results\E2E2_*`.
     - **Release 1.0 is proven from prep through Narvar.** The only untested link is a real NetSuite receipt with a disposition (needs N1/N2).
7a. **Final release as 1.0 (the user, 1 Dec; do this after the end-to-end test).** "delete the older 1.0 versions and create new version from 1.0.1 and make them as 1.0 so the initial code commit goes as 1.0".
   - Applies to landing, prep, send orchestrator and worker. Each final version (the latest tested one) becomes 01.00.0000 and the other versions are deleted.
   - **Backup done (1 Dec, about 21:35 IST):** the user exported the CARs by hand. API export is blocked for this account. Files: `INT2\docs\rollback\MS_DEV-NS90_ADW2NVAR_2026-12-01.car` and `MS_DEV-NS90_NS2ADW_2026-12-01.car`. Both contain every INT2 version before the release. They hold encrypted connection settings: keep them local. Release plan: `INT2\docs\INT2_RELEASE_1.0_PLAN.md`. Keep the call-path rules: same identifiers; prep calls the orchestrator by major version 01.
   - Leftovers to delete at the same time ("delete them as necessary"):
     - project ZZ_TO_DELETE_MS_DEV_NS90_ADW2NVAR;
     - the copy of INT1's orchestrator in ADW2NVAR. Never touch the original in ADW2NS;
     - the unused land clones in NS2ADW. One of them, NS_EXTRA_TO_LAND_ADW_ITEMR, has been locked by the user's account since 13 Nov;
     - the unused ADW tables NS_LAND_ITEM_RECEIPT / _LINE;
     - the test integration and its test connection.
   - Don't touch TEMP_RMA: its owner is unknown.
   - OIC deletes and activations need the user's yes typed in the OIC session; its permission check refuses relayed approvals.
   - The deck (`INT2\docs\INT2_Flow_Overview.pptx`) already shows this final state. By the user's request it has no leftovers, no HANDOFF and no build-process detail. Its source is `build_deck.js` in Claude's scratchpad and is not kept in the project.
7. **Before go-live:**
   - Remove the test workarounds.
   - Drop the unused `NS90_NS_LANDING.NS_LAND_ITEM_RECEIPT` / `_LINE` tables and their unused land clones.
   - Delete OIC project `ZZ_TO_DELETE_MS_DEV_NS90_ADW2NVAR` and the intermediate copy of INT1's orchestrator in ADW2NVAR (the user's OK is needed). Both copies carry INT1's name and identifier `ADW_SEND_FOR_NS_RETU_AUTH_ORCH`. Delete them only inside our two projects, never the source in `MS_DEV-NS90_ADW2NS`.
   - **INT1's owner removes the TEMP `approved` eligible status** (id 117 in `NVAR_RETURN_STATIC_LOOKUP`). While it's active, every INT2 approval feeds that return back into INT1's RA creation.
   - Send the IDD/FLM corrections to Thomas.
   - Turn off the `ITEM_RECEIPT_CONFIG_LOOKUP` override flags, if not already done (§8.3 needs this before L3 and any send).
   - Turn on the 15-minute schedule.
   - **Rotate the Narvar read token**, which was pasted into a chat on 30 Nov, and align the OIC and Bitwarden passwords. INT1 reads with this token, so do it together with INT1's owner.
   - Run `narvar_poc.ps1 -Forget`, and clear `narvarAuthorization` in the Postman environment "Narvar - hockey-monkey-us-staging" (it has held the OIC token as a local value since 30 Nov).
   - Delete the test integration `TEST_NVAR_Return_Approval_POST` and its connection `NARVAR_APPROVAL_TEST` in `MS_DEV-NS90_ADW2NVAR` (the user's OK is needed).

## 9. Parallel sessions started on 30 Nov 2026

| Session | ID | Result |
|---|---|---|
| Build INT2 Narvar OIC integrations | `local_c36e7ea5-a2ce-4978-87a6-29f7b7657b12` | Paused cleanly on the evening of 30 Nov, then resumed on 1 Dec. On 1 Dec:
- verification done: fixes C11 and C12, and findings W1–W5, O1, O2;
- worker 01.00.0001 started (C13, C14);
- asked at about 02:10 IST to pause safely until the 4:31 am resume.

The worker and orchestrator 01.00.0000 are Active; prep 01.00.0001 and landing 01.00.0001 are Configured. Log: `INT2\docs\OIC_BUILD_LOG.md` ("Still open"). |
| (same session, 1 Dec afternoon) | | O1, the prep audit fix (C15) and L3 + sc11 (C16) are built. Prep and landing 01.00.0001 were activated with Production tracing; the landing schedule is not started, and landing 01.00.0000 is the rollback. Worker and orchestrator 01.00.0001 are verified and not active. It is waiting for Claude's "go" for L2 test T1. |
| Build Narvar approval POST test integration (`nvar-post-test`) | `local_e5482d29-9cb9-47f0-aa4d-89ef39ca1a26` | Started 1 Dec at the user's request ("in parallel, build a small POST API call integration for testing"). Builds `TEST_NVAR_Return_Approval_POST` and connection `NARVAR_APPROVAL_TEST` in ADW2NVAR. It doesn't activate or run them. Log: `INT2\docs\OIC_TEST_POST_BUILD_LOG.md`. |
| Draft INT2 IDD/FLM corrections | `local_bbfa12c2-06a6-4037-8053-b1b09866537a` | Done: `INT2\docs\INT2_IDD_FLM_Corrections.md` |
| Design INT2 write-back to NetSuite | `local_5a069a07-41be-4dfb-8586-c7e1f0b8e986` | Done: `INT2\docs\INT2_Writeback_Design.md` |

## 10. Decisions (with dates)

| When | Decision |
|---|---|
| 13 Nov (chat) | Land item receipts in the shared `NS_LAND_TRANSACTION` / `_LINE` tables, as Stussy does. `NS_LAND_ITEM_RECEIPT` was created but is unused. |
| 24 Nov (chat) | Prep schema `NS90_NVAR_PREPARED`. One prep header per item receipt, with `call_reference_id` = the IR internal ID. Missing data → `Hold`. Already acknowledged → `Suppressed`. 5 retries. |
| 30 Nov | W-D1 to W-D4: credentials are looked up per record (the shop domain from `<store>.NVAR`, the approval credential from `<store>.NVAR_POST`, D3), `CONNECTION_CONFIG_LOOKUP` uses `SYSTEM_ID` (INT1 convention), headers are sent per call, and the response ID and body are stored. The planned security policy None for `NARVAR_RMA_REST` is **not applied**, because INT1 shares it (§8.6). W-D5: any 2xx is success; `X-Request-ID` is the acknowledgement. |
| 30 Nov | The worker saves **one result per record right after its POST** (no page-wide status list). Worker IDs are unique per call. |
| 30 Nov | The OIC send integrations live in **new project `MS_DEV-NS90_ADW2NVAR`**. They are built new, not by importing the Stussy CAR. RMA Post Credentials go in `CONNECTION_CONFIG_LOOKUP` row `<store>.NVAR_POST`. |
| 30 Nov | Changes to existing integrations go into **new versions** (standing rule). |
| 30 Nov | `ADW_Send_for_NVAR_ItemReceipt_Worker` 01.00.0000 was **activated** on the user's answer "You activate it" in the OIC session, because the orchestrator's Integration action only lists active integrations. It has no schedule, and nothing calls it until the orchestrator is activated. |
| 30 Nov | `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` was set to Public and **activated** on the user's answer "You activate it (Recommended)" in the OIC session (21:26 IST), so that prep 01.00.0001 can call it. |
| 30 Nov | Prep 01.00.0001 passes `tgt_system_id` to the orchestrator from its own trigger field `tgtSystemId` (OIC log D8), not the literal `monkey-sports-sbx.ADW`. That way prep, the eligible count and the send always agree. |
| 30 Nov | **INT1 is not ours** (it belongs to another team member). Don't change INT1 objects. Coordinate with INT1's owner on anything shared: the `NARVAR_RMA_REST` connection, rotating the read token, and Narvar approvals on returns INT1 has landed. |
| 30 Nov | Test data: **ADW-only** end-to-end setup on IR0000107 → 77KWNE5, with no NetSuite edits. The INT1 route looked blocked that morning (INT1 hadn't run yet), but it is INT1's owner's flow anyway. |
| 1 Dec | The user approved building new versions 01.00.0001 of the active worker and orchestrator, with fixes W2, W1, W4, O1 and O2 ("Yes, build them"). They are not to be activated without the user. W3 and W5 aren't included. |
| 1 Dec | The user's priority: **"Focus on the INT2 integrations first."** INT1 coordination (the note to INT1's owner and similar) waits, unless it blocks INT2. |
| 1 Dec | **D-UUID:** `call_reference_id` = UUIDv5 under NAMESPACE_URL of `urn:monkeysports:int2:itemreceipt:<SRC_SYSTEM_ID>:<IR internal ID>`, so the same receipt always gets the same ID. The user approved it, including the compile ("UUID call reference (Recommended)"). |
| 1 Dec | The user also approved the prep audit status fix in prep 01.00.0001, activating prep 01.00.0001 and adding L3 to landing 01.00.0001, and activating landing 01.00.0001 and running the L2 test twice. Their selections: "Prep audit status fix", "Activate prep, wire L3", "Activate landing, L2 test". |
| 1 Dec | In the OIC session, the user approved building **prep 01.00.0002** with TransformData re-pointed to the NS2NVAR package ("Yes, build it"). Activating it is a separate yes. In the POST test session they said "activate it with Debug tracing and test" for `TEST_NVAR_Return_Approval_POST`. |
| 1 Dec | The user: Narvar's merchant POST API only whitelists **OIC outbound IPs**, so the end-to-end test is done from OIC only. They asked for a small POST test integration, built in parallel ("Meanwhile in parallel, build a small POST API call integration for testing"), and said "keep working autonomously". Activating it and each Narvar POST still need the user's yes (standing rules). |

## 11. File map (`E:\MonkeySports`)

| Path | What |
|---|---|
| `HANDOFF.md` | This file |
| `CLAUDE.md` | Auto-loaded instructions: read this file first, plus the standing rules |
| `INT2\docs\` | `INT2_Narvar_Worker_Build_Steps.md` (OIC build spec), `L2_Fix_Dependent_Row_Reset.md`, `INT2_Narvar_POC_Results.md` (Narvar tests and run sheet), `OIC_BUILD_LOG.md` (what the OIC session changed in OIC), `INT2_IDD_FLM_Corrections.md`, `INT2_Writeback_Design.md` |
| `INT2\adw\run_sql.ps1` | Runs a SQL file in ADW through SQLcl `mhi_adw` |
| `INT2\adw\prep\` | `NS90_NVAR_PREPARED_ITEM_RECEIPT_DDL.sql`, `NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.sql` (**current**, compiled), `NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG_TEST.sql` |
| `INT2\adw\send\` | `PREP_TO_NVAR_ITEM_RECEIPT_PKG.sql` (**current**, compiled), `PREP_TO_NVAR_ITEM_RECEIPT_PKG_TEST.sql`, `PREP_TO_NVAR_ITEM_RECEIPT_PKG_SELFTEST.sql` (self-cleaning, 35 checks) |
| `INT2\adw\tests\` | `E2E_TEST_SETUP_77KWNE5.sql` |
| `INT2\narvar-poc\` | `narvar_poc.ps1`, `poc-bodies\` (T1, T2, T5, T5c, T6b, T7), `postman\` (collection and environment; superseded by the script) |
| `INT2\oic\` | `lookups\ITEM_RECEIPT_CONFIG_LOOKUP.csv`, `samples\item_receipt_*_sample.json` |
| `INT2\reviews\` | Raw output of the 30 Nov agent reviews (send package, Postman collection, L2 trace and challenge). They are historical and mention the old folder names (`int2-worker`, `chat-files`). |
| `reference\claude-ai-chat\` | `transcript.txt` (the full claude.ai design chat, Nov 10–30), `pasted\`, `outputs\` (the chat's original outputs, **superseded or unused**: original prep package, unused `NS_LAND_ITEM_RECEIPT` DDL, land-clone mappings) |
| `reference\uploads\` | Inputs: IDD v0.3 (2 versions), FLM v0.1, the CAR exports (MonkeySports NS2ADW and NVAR2ADW, Stussy NS2ADW and ADW2BKMN, another NS2ADW), ADW exports (xlsx/csv), OIC flow logs, `screenshots\` |

**Outside the project:**
- Claude memory: `C:\Users\manir\.claude\projects\E--MonkeySports\memory\` (index `MEMORY.md`).
- Narvar POC data: `%LOCALAPPDATA%\int2-narvar\`.
- SQLcl saved connection: `%APPDATA%\DBTools\`.

## 12. Gotchas learned

- ADW `MEDIUM` service: **parallel DML is on**. A statement that reads a table after a parallel change in the same transaction fails (ORA-12838), and parent/child deletes in one transaction can deadlock (ORA-12860). Use `/*+ NO_PARALLEL DISABLE_PARALLEL_DML */` and commit between them.
- Comparing `TIMESTAMP` columns with `SYSTIMESTAMP` depends on the session time zone. Always use `SYS_EXTRACT_UTC(SYSTIMESTAMP)`.
- Local PL/SQL functions can't be called inside SQL (PLS-00231). Assign to a variable first.
- OIC's Create Project dialog turns `-` into `_` in the identifier. Type the identifier by hand: the common-project rule needs `MS_DEV-…`.
- **The landing's logger `lg2` (LogRequestPayload) records the NetSuite `accessToken`, even at Production tracing** (2 occurrences in the 24 Nov flow log). Never open or print it, or the `m1`/`i1` payloads. From a downloaded flow log, extract only milestone names and `flowEventCreationDate`. Retiring `lg2` belongs in a later landing version (the user's call).
- **Read-only OIC extracts don't show which ADW package an invoke calls.** Prep's TransformData still pointed at Stussy's NS2LOOP package although the log said "checked". Verify ADW bindings in View mode or in the JCA.
- The 13 Nov export (`reference\uploads\MS_DEV-NS90_NS2ADW__1_.car`) holds an encrypted `ConnectionString`. Review agents copied it into 16 local transcript files under `C:\Users\manir\.claude\projects\E--MonkeySports\` (workflows `wf_483b0963-993`, `wf_4dabe806-513`, `wf_eb8046f8-7fd`, two OIC-session workflows, and the OIC session's main transcript). It isn't plaintext, and it isn't in any doc. Deleting those files is the user's call. Future agents shouldn't print JCA connection properties.
- A flashback `VERSIONS` query on `NS90_NS_LANDING.NS_LAND_TRANSACTION` raised **ORA-00600 [kdsgrp1-kdsgnp1]** in a parallel query server (read-only; nothing changed). Don't use flashback on the land tables. Flashback on `GN_LOOKUP_DEPENDENT_INTEGRATIONS` works (undo retention 7 days).
- L2 evidence: Production tracing shows invokes, loggers and while iterations, but not waits, routes or assignments inside loops. The OIC instance status proves nothing, because the F route, the poll cap and a caught fault all end "Succeeded". Prove the wait and the Y from UTC event times plus ADW: `INT2\adw\tests\L2_POSTRUN_EVIDENCE.sql` (X1–X7) and `L2_POSTRUN_BLAST_RADIUS.sql`. **Save T1's outputs before T2**: T2 overwrites the land and prep evidence.
- Narvar's approval POST only accepts **OIC outbound IPs** (the user, 1 Dec). From Postman or this PC it answers 401 whatever the credential, so send approvals from OIC only. GET reads work from anywhere.
- Postman web's Cloud Agent can't read Vault secrets: the header goes out empty and Narvar answers 403. Paste the value straight into the environment variable (a local value; don't Share it), or use `narvar_poc.ps1`.
- In NetSuite, don't navigate the tab while 2FA is completing, or the login is lost.
- Narvar: **401** `unauthorized` means the credential is refused. **403** `forbidden` means there's no credential, or the `X-Narvar-Shop-Domain` header doesn't match it. A key that reads fine can still be refused for approvals.
- OIC's ADW adapter **"Validate SQL Query" executes the statement.** The L2 UPDATE really ran once on the shared `GN_LOOKUP_DEPENDENT_INTEGRATIONS`; 0 rows changed only because no bind values were set. Validate DML only when it can't match a row, or ask first.
- OIC's "Copy integration" keeps the source's name and identifier, so a copy of an INT1 integration in our project looks exactly like INT1's. Check the project before deleting.
