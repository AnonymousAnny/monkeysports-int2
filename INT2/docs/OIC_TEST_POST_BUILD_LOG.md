# INT2 test integration: one Narvar approval POST from OIC (build log)

Built on 1 Dec 2026 by a Claude Code side session, in its own Chrome tab, in project `MS_DEV-NS90_ADW2NVAR` (instance `ns90-integrate-ms-dev-oic-axpt2edyuchy-or`).
Why: Narvar's merchant POST API only accepts calls from whitelisted OIC outbound IPs (user, 1 Dec), so approval tests must run from OIC.

**Not activated, not run.** No Narvar call was made. Nothing in COMMON, INT1, `NARVAR_RMA_REST`, or the worker / orchestrator / prep / landing integrations was changed (the worker 01.00.0001 was only read, through a `lock=false` workspace). No lookup values were displayed or read.

## 1. Connection `NARVAR_APPROVAL_TEST` (done)

| Item | Value |
|---|---|
| Adapter / role | REST, **Invoke** (API role `TARGET`) |
| Identifier | `NARVAR_APPROVAL_TEST` |
| Connection type | REST API Base URL (`restUrl`) |
| Connection URL | `https://szero.narvar.com`, read from COMMON's `NARVAR_RMA_REST` through the API (GET only; same `connectionType` and `connectionUrl`) |
| Security | **No Security Policy** (API `securityPolicy` = `NONE`, no security properties), so the only `Authorization` header is the one the integration sets |
| Access type | Public gateway (COMMON's connection has no agent either) |
| Share with other projects | Off |
| Test | **"Connection NARVAR_APPROVAL_TEST was tested successfully"** (1 Dec, about 13:33 IST). For a REST connection with no security policy this is OIC's own check; no POST was sent. Saved again after the test. |
| State (API) | `CONFIGURED`, 100 %, not locked |

## 2. Integration `TEST_NVAR_Return_Approval_POST` (done)

Identifier **`TEST_NVAR_RETURN_APPROV_POST`**, version **01.00.0000**, app-driven, scope Private. State (API, after closing the editor): **`CONFIGURED`, not locked, blueprint `hasErrorsFlag=false`, `hasWarningsFlag=false`, no messages.**

- **Trigger** `Trigger` on `REST_TRIGGER`: `POST /approval`, synchronous (`push-sync`), JSON request and response from the samples in the brief (`item_id` and `quantity` typed as numbers).
- **Business identifiers:** `tracking_var_1` = `approval/rma_number` (primary), `tracking_var_2` = `approval/call_reference_id`. Neither is a secret.

Flow, as re-extracted read-only (`workspace?lock=false`), with `W` = `/ns12:execute/ns17:request-wrapper/ns17:`:

| Node | What it does |
|---|---|
| `InitializeVariables` (l0) | `commonProjectId` = `concat(substring-before(substring-after(…ConnectivityProperties/RestAPI/http.request.uri, '/project/'), '-'), '-NS90_COMMON')` (the worker's rule). `result`, `httpStatus`, `xRequestId`, `errorCode`, `errorReason`, `errorDetails` = `''`, declared at top level so the scope and its handler update them. |
| `AssignCredentials` (l1) | `accessToken` = `dvm:sharedLookupValue($commonProjectId, 'CONNECTION_CONFIG_LOOKUP', 'SYSTEM_ID', W credentialRow, 'ACCESS_TOKEN', '')`. `shopDomain` = `normalize-space(W shopDomain)`. `authHeaderPresent` = `string(normalize-space($accessToken) != '')`. |
| Switch s0, route `NoShopDomainInRequest` | `normalize-space($shopDomain) = ''` → `UseLookupShopDomain`: `shopDomain` = `normalize-space(dvm:sharedLookupValue(…, W credentialRow, 'ACCOUNT_ID', ''))` (existing variable picked, not a new one). |
| Switch s1, route `NoCredentials` | `normalize-space($accessToken) = ''` → `SetNoCredentials`: `result` = `'NO_CREDENTIALS'`, `errorDetails` = `concat('No ACCESS_TOKEN in CONNECTION_CONFIG_LOOKUP (', $commonProjectId, ') for SYSTEM_ID ', credentialRow, '. Narvar was not called.')`. |
| Switch s1, route `DryRun` | `translate(normalize-space(W dryRun), 'TRUE', 'true') = 'true'` → `SetDryRun`: `result` = `'DRY_RUN'`, `errorDetails` = `concat('DRY RUN, Narvar not called. Would POST /merchant/returns/approval with rma_number=', …, ', call_reference_id=', …, ', items=', count(items), ', X-Narvar-Shop-Domain=', $shopDomain, ', Authorization scheme=', substring-before($accessToken, ' '), '.')`. `authHeaderPresent` is `'true'` here by construction (the token is not empty on this route). |
| Switch s1, `Otherwise` | Scope **`SendScope`**: map `m1` → REST invoke **`PostApproval`** on `NARVAR_APPROVAL_TEST` (`POST /merchant/returns/approval`, JSON request, no response body, custom request headers `Authorization` and `X-Narvar-Shop-Domain`, custom response header `X-Request-ID`, "Disable automatic retries for HTTP 504" ticked so one call is one POST) → `SetSent`: `result` = `'SENT'`, `httpStatus` = `$PostApproval/…/ConnectivityProperties/RestAPI/http.response.status`, `xRequestId` = `$PostApproval/…/HTTPHeaders/CustomHTTPHeaders/X-Request-ID`. |
| `SendScope` Default Handler | `SetFailed`: `result` = `'FAILED'`, `errorCode` / `errorReason` / `errorDetails` = `$SendScopeFaultObject/ics:fault/ics:errorCode` / `reason` / `details`. |
| `LogSummary` (lg0) | Logger, **Always**: `concat('TEST_NVAR_Return_Approval_POST: result=', $result, ', httpStatus=', …, ', errorCode=', …, ', xRequestId=', …, ', credentialRow=', …, ', shopDomain=', …, ', rma_number=', …, ', call_reference_id=', …, ', dryRun=', …, ', authHeaderPresent=', …)`. No token. |
| Response map `m0` | `result`, `httpStatus`, `xRequestId`, `errorCode`, `errorReason`, `errorDetails` ← the variables; `credentialRowUsed` ← request `credentialRow`; `authHeaderPresent` ← `$authHeaderPresent`; `shopDomainUsed` ← `$shopDomain`. No token. |

Map `m1` (PostApproval request), XSLT re-read: `Authorization` ← `$accessToken` (verbatim), `X-Narvar-Shop-Domain` ← `$shopDomain`; `rma_number`, `call_reference_id` ← `approval/…`; one `items` per `approval/items` with `item_sku` and `item_id` **only when not empty** (`xsl:if normalize-space(...) != ''`, as the worker), `quantity`, `status`. "Successfully validated" in the mapper.

**Token check:** `$accessToken` is read only by `a9` (`authHeaderPresent`), the `NoCredentials` condition, the dry-run `substring-before($accessToken,' ')` (the scheme word only) and the `Authorization` header in `m1`. It is not in the response map, the logger or a tracking field.

## 3. Checks

- Blueprint through the API: no errors, no warnings, status `CONFIGURED`.
- Read-only re-extract of the flow and of both maps' XSLT (`prepare` with `readonly:true` + `fetchXSLDoc`), compared with section 2: all as listed.
- Not locked (connection and integration), not active, never run. The read-only workspaces need no cleanup.

## 4. Unexpected, and deviations

- **COMMON `NARVAR_RMA_REST` reports security policy `NONE`** through the API (last updated 18 Nov), while the ADW2NVAR override reports `BASIC_AUTH`. HANDOFF §8.6 assumes COMMON is Basic Auth. Read only; nothing changed.
- **`dvm:` in assign expressions.** A typed `dvm:sharedLookupValue` fails ("Prefix must resolve to a namespace: dvm"). OIC's fix, the shared-lookup wizard, previews the lookup's rows, so it was **not** used on `CONNECTION_CONFIG_LOOKUP` (opened to step 1 once and cancelled; no values shown). Workaround: drop the plain `lookupValue` function in developer view, run its wizard on this project's harmless `JOB_AUDIT_LOOKUP` (job names), drop `credentialRow` onto the `srcValuePlaceHolder`, save, then edit the text to the `sharedLookupValue` call; the stored namespace context keeps `dvm`. Used for `a7` and `a10`.
- Two direct API PATCH attempts on assignment `a7` while debugging this: one on a read-only workspace (refused, HTTP 412 "not locked") and one on the editor's workspace (refused, HTTP 400). Neither changed anything (re-read after each).
- Typed input in the shared Chrome often missed (focus moved to the other session), so values were set by simulated drag-and-drop and by setting field values with script in my own tab; every value was re-read through the API afterwards.
- `dryRun` is matched case-insensitively and trimmed (`'TRUE'`, `' true '` also give `DRY_RUN`); the brief said `dryRun = 'true'`. Anything else sends.
- On `FAILED`, `xRequestId` stays empty: OIC's REST fault carries code, reason and details, not response headers.

## 5. Activation and test runs (1 Dec 2026, on the user's "activate it with Debug tracing and test")

- **Activated** 01.00.0000 with **Debug** tracing, as the user asked (API: `ACTIVATED`, `ACTIVATION_SUCCEEDED`, tracing and payload tracing on; OIC keeps Debug data 24 h and resets to Production after 24 h). "Allow to run again" and payload validation left off. Runtime endpoint: `POST /ic/api/integration/v2/flows/rest/project/MS_DEV-NS90_ADW2NVAR/TEST_NVAR_RETURN_APPROV_POST/1.0/approval`.
- **Debug caveat:** the activity stream of these instances holds the token (assignment values and the invoke's `Authorization` header) for 24 h. It was not opened. Delete the instances or deactivate if that matters before then.
- All three runs from OIC's Run page; one call each; `call_reference_id` `ccac022b-c335-4724-ae06-78e89c562fb7` (fresh), item `MS2382461` ×1 `rejected`, no `item_id`.

| # | Run | Instance | OIC HTTP | Result |
|---|---|---|---|---|
| 1 | Dry run: row `hockey-monkey-us-staging.NVAR`, shop domain given, `dryRun` `"true"` | `uo17l-1lEfG7ywO8occTIw` | 200 | `DRY_RUN`; `authHeaderPresent` `true`; summary: rma `POC-DOES-NOT-EXIST-0001`, the call ID, items 1, shop `hockey-monkey-us-staging.myshopify.com`, scheme `Basic`. Narvar not called. |
| 2 | Guard: row `hockey-monkey-us-staging.DOES_NOT_EXIST`, no shop domain, `dryRun` `"true"` | `1rHq3e1lEfG-zlMBGiohbQ` | 200 | `NO_CREDENTIALS`: "No ACCESS_TOKEN in CONNECTION_CONFIG_LOOKUP (MS_DEV-NS90_COMMON) for SYSTEM_ID hockey-monkey-us-staging.DOES_NOT_EXIST. Narvar was not called." `authHeaderPresent` `false`, `shopDomainUsed` empty (no row, so no ACCOUNT_ID). Confirms `commonProjectId` resolves to `MS_DEV-NS90_COMMON`. |
| 3 | **T6b, real POST**: row `hockey-monkey-us-staging.NVAR`, shop domain given, `dryRun` `"false"`, RMA `POC-DOES-NOT-EXIST-0001` | `6tgnBu1lEfG7ywO8occTIw` | 200 | `FAILED`, `errorCode` **404**. Narvar body **`{"status":"exception","errors":"Unable to find RMA"}`**; OIC: `ClientResponse{method=POST, uri=https://szero.narvar.com/merchant/returns/approval, status=404, reason=Not Found}`. `xRequestId` empty (OIC's REST fault has no response headers). No credential in the response. |

Monitoring API (read-only, last hour, checked before T1): exactly **3 instances** of `TEST_NVAR_RETURN_APPROV_POST` 01.00.0000, all `COMPLETED`, created 09:01:00, 09:01:47 and 09:02:21 UTC (14:31–14:32 IST). So exactly one real POST went to Narvar. T6b is `COMPLETED` because the scope's fault handler caught the 404 and the integration answered normally.

**Reading of T6b:** the same token, the same shop header and the same made-up RMA got **401 `unauthorized`** from this PC and Postman on 30 Nov (T6, T6b, T6c). From OIC, Narvar got past authentication and answered that the RMA doesn't exist. That fits the user's whitelist information: the read token in `hockey-monkey-us-staging.NVAR` appears to be accepted for approvals when the call comes from OIC. 404 is not in the spec's error list (401/403/422/429).

### T1 on a real return (1 Dec 2026, 14:38–14:40 IST)

The user asked for "a real test with real RMA and SKU" and chose, in an explicit question, **T1: reject `MS2382461` ×1 on `XN8L8BX`**, answering "Yes, they know" to whether INT1's owner had been told (HANDOFF §8.2).

| Step | What | Result |
|---|---|---|
| Read before (PC, `narvar_poc.ps1 -Call R`, GET) | `XN8L8BX` | `return_status` **initiated**, `refund_issued` false, `MS2382461` ×1 (`item_id` 51059970113593), `current_processing_state` empty. `X-Request-ID` 7c8a4825-07d1-4032-b6b4-dc8864941500. |
| Dry run from OIC | instance `5QI0_u1mEfG-zlMBGiohbQ` | `DRY_RUN`: would POST `rma_number=XN8L8BX`, `call_reference_id=83719389-96cb-5933-b707-195570445609`, items 1, shop `hockey-monkey-us-staging.myshopify.com`, scheme `Basic`. |
| **T1 from OIC (one call)** | instance `9tRHG-1mEfGO7MOnEV7MIg`; body `{"rma_number":"XN8L8BX","call_reference_id":"83719389-96cb-5933-b707-195570445609","items":[{"item_sku":"MS2382461","quantity":1,"status":"rejected"}]}`, row `hockey-monkey-us-staging.NVAR` | **`SENT`, `httpStatus` 200, `xRequestId` `0b412b6b-8690-443d-ae40-eae269cd7ba0`**, no error fields. |
| Read after (PC, `R` and `T0`) | `XN8L8BX` | `return_status` **rejected**, `refund_issued` false, item state still empty. Timeline: `initiated` → **`rejected`** at 09:09:51 UTC (14:39:51 IST), `by_user=system`. `X-Request-ID`s 0b9fe87f-8f56-42a7-b984-400fb12c0fa5 (R), 432dc421-c55f-4ff4-9a76-09fbde31b0fc (T0). |

**What T1 proves:**
- The credential in `hockey-monkey-us-staging.NVAR` (the read token INT1 uses) **is accepted for approvals when the call comes from OIC**. The 30 Nov 401s were the IP whitelist, not the credential.
- Narvar answers a successful approval with **HTTP 200** (the spec says 201), with `X-Request-ID`, and applies it right away (`initiated` → `rejected`; no refund).
- An approval on an `initiated` (not yet delivered) return is accepted.
- The v5 `call_reference_id` was accepted.
- `XN8L8BX` is no longer `initiated`, so INT1's eligibility rule (`initiated`, TEMP `approved`) no longer matches it.

## 5b. Simplified version 01.00.0001 (done, active with Audit tracing, 1 Dec 2026)

User: "trim the test integration and only keep what is needed for a simple test integration ... Then activate and perform the real test again." Per the standing rule, the trim is in a **new version 01.00.0001**. 01.00.0000 itself was not edited; activating 01.00.0001 deactivated it.

Flow of 01.00.0001 (read-only re-extract: `hasErrorsFlag` false, `hasWarningsFlag` false, status `ACTIVATED`, not locked):

| Step | Content |
|---|---|
| `InitializeVariables` (l0) | `commonProjectId` from the request URI (as before); `result`, `httpStatus`, `xRequestId`, `errorCode`, `errorReason`, `errorDetails` = `''`. |
| `AssignCredentials` (l1) | `accessToken` = `dvm:sharedLookupValue($commonProjectId, 'CONNECTION_CONFIG_LOOKUP', 'SYSTEM_ID', credentialRow, 'ACCESS_TOKEN', '')`; `shopDomain` = `normalize-space(request shopDomain)`; `authHeaderPresent` (unused). |
| Scope `SendScope` (t0) | Map `m1` → invoke `PostApproval` → `SetSent` (`result`='SENT', `httpStatus`, `xRequestId`). Default Handler `SetFailed` (`result`='FAILED', `errorCode`, `errorReason`, `errorDetails` from the fault). |
| Response map `m0` | `result`, `httpStatus`, `xRequestId`, `errorCode`, `errorDetails` ← the variables. |

- Trigger request: `credentialRow`, `shopDomain`, `approval{rma_number, call_reference_id, items[]}`. No `dryRun`. The shop domain now **must be in the request**: the lookup fallback is gone.
- Deleted: the `LogSummary` logger; the `NoShopDomainInRequest` switch; the main switch `s1` (`NoCredentials`, `DryRun`). Without the guard, a missing token row sends an empty `Authorization` and Narvar's 401 comes back as `FAILED`.
- Not trimmed, because they're harmless: the unused rows `authHeaderPresent` (a9) and `errorReason` (a5, a20). `m1` still reads `$shopDomain`, which is now just the trimmed request field.
- Response map `m0`: removed the elements that no longer exist in the trigger response (`errorReason`, `credentialRowUsed`, `authHeaderPresent`, `shopDomainUsed`) in the code view; "successfully validated".

### T1 repeat on 01.00.0001 (Audit tracing, per the user: "Activate in Audit mode")

| Step | Where | Result |
|---|---|---|
| Read before (PC, `R`) | `XN8L8BX` | `return_status` **rejected** (from the first T1), `refund_issued` false. |
| Activate | 01.00.0001, tracing **Audit** | `ACTIVATED`; 01.00.0000 now `CONFIGURED`. |
| **T1 repeat from OIC (one call)** | instance `NWBMQO2GEfG-zlMBGiohbQ`; body `{"credentialRow":"hockey-monkey-us-staging.NVAR","shopDomain":"hockey-monkey-us-staging.myshopify.com","approval":{"rma_number":"XN8L8BX","call_reference_id":"83719389-96cb-5933-b707-195570445609","items":[{"item_sku":"MS2382461","quantity":1,"status":"rejected"}]}}` | **`SENT`, `httpStatus` 200, `xRequestId` `c0c36122-39b4-425e-b786-88e20388a6b5`**, `errorCode` and `errorDetails` empty. |
| Read after (PC, `R` and `T0`) | `XN8L8BX` | still `rejected`, `refund_issued` false. Timeline unchanged: there is still one `rejected` entry, at 09:09:51 UTC. So Narvar answers 200 to a repeat with the same `call_reference_id` and adds nothing (this covers T5). `X-Request-ID`s 9a6e0b68-97e9-456f-8f6b-2a2a39147765 (R), 6b98cc57-94a3-4860-9aa2-a000512d7fa0 (T0). |

Audit tracing stores the trigger and invoke payloads for 8 days. The `PostApproval` request carries the `Authorization` header (token), so instance `NWBMQO2GEfG-zlMBGiohbQ`'s activity stream holds it. Its payload events were not opened.

The independent review workflow started after T6b was stopped at the usage limit, unfinished; T1 answered its main question.

## 6. Next steps (for the user)

1. **Tracing / clean-up:** 01.00.0001 is active with **Audit** (the user's standing rule for testing). The test integration is to be deleted later. Deactivating and deleting both versions also removes the instances whose activity streams hold the token: the five 01.00.0000 runs (Debug) and `NWBMQO2GEfG-zlMBGiohbQ` (Audit).
2. **No further Narvar calls without a specific yes.** Left on the run sheet:
   - T5 (same `call_reference_id` again): effectively covered by the 01.00.0001 repeat (200, no new timeline entry).
   - T5c: the same body with a new ID.
   - Both on `XN8L8BX`, which is now `rejected`, so their result may reflect that state.
   - T2 (approve `ALANXYA`) releases a refund; the team and INT1's owner come first.
3. **For the INT2 build** (parent session / user):
   - **D3:** the worker reads `<store>.NVAR_POST`, which doesn't exist, while T1 shows the `.NVAR` token works for approvals from OIC. Either add `.NVAR_POST` with the same value (the lookup is locked by INT1's owner) or point a new worker version at `.NVAR`.
   - **Success code:** Narvar returns 200, not 201. The worker treats any 2xx as success, so that is fine.
   - **Unknown RMA:** Narvar returns 404 "Unable to find RMA". Worker 01.00.0001 classifies other 4xx as `Failed`, which fits.
   - **`NARVAR_RMA_REST`:** the ADW2NVAR override reports `BASIC_AUTH` (COMMON reports `NONE`), and the worker sends its own `Authorization` through it. This test used a no-security connection, so check that path before the first INT2 send.
