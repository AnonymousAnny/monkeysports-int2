# INT2: Narvar API POC results (staging store `hockey-monkey-us-staging`)

> **Update 1 Dec 2026 (the user):** Narvar's merchant POST API only accepts calls from whitelisted **OIC outbound IPs**. Every approval POST below (T6–T1-B, P-T1) was sent from this PC or Postman, so their 401s are most likely the IP whitelist, not the credential. **Finding 1 and the Conclusion are therefore unproven.** The GET results (S1, T0, R, H1, P-S1) are unaffected. Approval tests now run from OIC only, through the test integration `TEST_NVAR_Return_Approval_POST` in `MS_DEV-NS90_ADW2NVAR` (HANDOFF §8.0). Test the existing `.NVAR` token from OIC first, starting with T6b.

Run on 30 Nov 2026 with [narvar_poc.ps1](../narvar-poc/narvar_poc.ps1). The Postman collection reached Narvar, but its token went into Postman's local Vault, which the web app's Cloud Agent can't read, so it sent an empty `Authorization` header. The script makes the same calls.

**Setup:** taken from the OIC lookup `MS_DEV-NS90_COMMON` → `CONNECTION_CONFIG_LOOKUP`, row `hockey-monkey-us-staging.NVAR` (connection `MS_NVAR_HMUS_STG`).

| Item | Value |
|---|---|
| Base URL | `https://szero.narvar.com` |
| `X-Narvar-Shop-Domain` | `hockey-monkey-us-staging.myshopify.com` |
| Read credential | the row's `ACCESS_TOKEN`, an 84-character value that already includes `Basic `, sent verbatim (the same as INT1) |

## Results

| Test | Call | Result |
|---|---|---|
| S1 | `GET /api/returns?updated_since=2026-11-01T00:00:00Z&per_page=10&page=1` | **200** in 1.4 s. Body `{status:"ok", data:[10 returns], next_timestamp}`. The response carries headers `x-rate-limit-limit: 500`, `x-rate-limit-remaining`, `x-rate-limit-reset` (in seconds) and `X-Request-ID`. |
| T0 | `GET /api/v1/returns/77KWNE5/timeline_items` | **200**. Body `{data:[{by_user, user, description, rma_enabled, status, timeline_item_type, timestamp}]}`, which is a `data` array, not the single object the public spec shows. 77KWNE5 went `started` → `initiated` → `delivered_to_retailer`. |
| T6 | `POST /merchant/returns/approval` with an RMA that doesn't exist, sent with the read credential | **401** `{"status":"unauthorized"}`. Nothing changed in Narvar. |
| T6b | The same, with a fresh UUID, sent with the **Bitwarden login** "Narvar API Key hockey-monkey-us-staging". It is the same username but a different password from the OIC token. | **401** `{"status":"unauthorized"}`. The same login gets **200** on `GET /api/returns?rma_number=77KWNE5`, so it's a valid read key too. |
| T6c | T6b again with the **OIC lookup token** (which the team says works), exactly `Content-Type: application/json` and no `Accept` header | **401** `{"status":"unauthorized"}`, so request format isn't the cause. |
| T1 | `POST /merchant/returns/approval` on the **real** return XN8L8BX (body `T1_reject_XN8L8BX.json`: reject MS2382461 ×1, `call_reference_id` 7aad5293-acd6-426b-9507-d9b924dc7f7c), OIC lookup token, header `hockey-monkey-us-staging.myshopify.com`. Sent 30 Nov, 18:49:31 IST. | **401** `{"status":"unauthorized"}`, 0.29 s server time. `X-Request-ID` 2601fbfc-af81-4531-a48a-91230d4278ca. |
| T1-A | T1 again (same body and ID) with header `hockey-monkey-us-staging`, the retailer name without `.myshopify.com` | **401**. `X-Request-ID` 02a4c2e0-46ae-4714-8d1c-c78778120110. |
| T1-B | T1 again (same body and ID) with the **Bitwarden login** and the normal header | **401**. `X-Request-ID` 1e6463bd-2d49-4779-979f-bf5982e2cbf9. |
| R | `GET /api/returns?rma_number=XN8L8BX` before T1 and after T1-B | **200** both times, unchanged: `return_status` initiated, `current_processing_state` empty, `refund_issued` false. **Nothing changed in Narvar.** |
| H1 | The same read with the lookup token and a **made-up shop header** (`no-such-shop-int2-test.myshopify.com`) | **403** `{"status":"forbidden"}`. Narvar checks the shop header against the credential, and the real header passes (200), so the header isn't the cause either. |
| P-S1 | S1 sent live from **Postman web** (Cloud Agent), with the OIC token pasted into the environment variable `narvarAuthorization`. 30 Nov, about 19:05 IST. | **200** in 2.2 s, 10 returns. `X-Request-ID` cb99397e-5382-4913-8129-3abec15269f6. |
| P-T1 | T1 sent live from **Postman web** with the same token, the 30 Nov T1 body (`call_reference_id` 7aad5293-…; the file now holds the new ID for the retry), and the same headers | **401** `{"status":"unauthorized"}` in 792 ms. `X-Request-ID` 10b4bdc7-af7a-4748-a5a7-7e5da4b5ca2b. Read-back at 19:06: unchanged. |

**Caveat resolved (30 Nov):** T6, T6b and T6c used a made-up RMA number, so T1 repeated the call on the real return XN8L8BX. It got the same 401 with both credentials, so the made-up RMA numbers were not the cause. The live Postman run (P-S1, P-T1) gives the same result from a different client and network, so nothing in the script or this PC causes it.

**Lookup check (30 Nov, metadata only, no values read):** the OIC row `hockey-monkey-us-staging.NVAR` (connection `MS_NVAR_HMUS_STG`) has exactly one credential, `ACCESS_TOKEN` (84 characters, `Basic …`). Its NOTES say: "ACCESS_TOKEN = base64 of **RMA Post Credentials** (username:password); call sends Authorization: Basic …". That is the credential type the spec requires for every call, approvals included. **T1 shows this token is refused for approvals on a real return.** So either the NOTES are wrong (the token has the same username as the Bitwarden item called "Narvar API Key", so it is probably the read API key), or this credential has no approval rights.

The lookup holds five Narvar store rows: hockey-monkey-us-staging (84-character `Basic …` token), goalie-monkey-staging (58, `Basic …`), and baseball-monkey-staging, lacrosse-monkey-staging and hockey-monkey-ca-staging (35 characters each, no `Basic ` prefix, probably placeholders or incomplete).

**Conclusion (confirmed by T1 and H1, 30 Nov):** two different working API keys both read returns and are both refused by the approval endpoint, on a real return too. The request format (T6c), the return (T1) and the shop header (H1) are ruled out, so only the credential is left. Approvals need the store's separate **RMA Post Credentials**, or another auth setup that Narvar enables per store. Also, the OIC lookup and Bitwarden hold **different** passwords for the same API user. The team should agree which one is current; the OIC one was pasted into a chat and should be rotated.

## Narvar spec, version shared with MHI (30 Nov)

This is the keyed link from the user's Outlook draft: speca.io "Narvar Shopify RMA Spec" (the key stays in the draft and isn't copied here). It confirms and sharpens the public spec:

- **Auth for every call, including the approval:** "HTTP Basic Auth. Credentials are created on the Settings → Advanced → RMA Post Credentials page." There is no HMAC or signature scheme in this version.
- **`POST /merchant/returns/approval`:**
  - The header `X-Narvar-Shop-Domain` is required.
  - Success is **201 Created** with only rate-limit headers and **no body**.
  - Validation errors are **422** `{"status":"invalid_parameters","message":"…"}`.
- **`call_reference_id` is "String, uuid, required"**, and "we will ignore additional updates with the same ID". Our prep used to send the item receipt's internal ID (e.g. `29804`), which is **not a UUID**. Since 1 Dec it sends a deterministic version 5 UUID per receipt: decision **D-UUID** below.
- **`items[].item_id` is a Number** (the Shopify line-item ID) and is required only if `item_sku` isn't given. The worker must send it as a JSON number, not a string.
- Optional body fields: `process_refund` (default true), `total_refund_override_amount` / `_currency`, and the partial-refund flags.
- Other endpoints: `POST /merchant/returns/shipment_status` (sets delivered/received and so on, with an optional `note`), and `GET /api/returns` with `rma_number`, or `page`/`per_page`, or the `next_timestamp` cursor.

**D-UUID (decided 1 Dec, approved by the user):** the prep sends a **deterministic UUID derived from the receipt** instead of the item receipt ID (`29804`). `call_reference_id` is the UUIDv5 under NAMESPACE_URL of `urn:monkeysports:int2:itemreceipt:<SRC_SYSTEM_ID>:<ID>` (`ID` is the receipt's internal ID), in lower case. The prep package's public function `call_reference_uuid(p_src_system_id, p_item_receipt_id)` makes it and returns NULL when an input is NULL or blank. Example: `5318183-sb1.NS` / `29804` (IR0000107) → `ba67d5fc-ea1a-559e-8442-5dedfcc44b15`. Each receipt keeps that UUID for life (retries, re-preps), so it keeps "one approval per receipt", and per the spec Narvar ignores any later call that repeats it (finding 7). The package was compiled on 1 Dec and is VALID; `CALL_REFERENCE_UUID_TEST.sql` passed 21/21. The 6 prep headers (all `Hold`) keep their old numeric IDs until their receipts are landed and prepared again. No approval has got through yet, so nothing shows that Narvar accepts a v5 UUID; the T1 retry tests that (step 3 status below).

**A team collection was attached to the same draft** (`MHI-MonkeySports.postman_collection.json`, in Downloads). It holds NetSuite SuiteQL and SOAP calls, plus one Narvar call: `GET /api/returns` with Basic auth, using the same read user. It has no approval request.

## Findings

1. **Approvals need a different credential** (concluded on 30 Nov from T1. **Unproven since 1 Dec:** the calls came from non-whitelisted IPs, see the update at the top). The credential we have, INT1's lookup token, works for both GET calls but is rejected by the approval call. INT1's lookup NOTES call that token the RMA Post Credentials. So either it is really a read key, or these credentials don't have approval rights; Narvar or the team has to say which. Narvar's public spec ("Narvar Shopify RMA", *Send updates from warehouse to Narvar*) and IDD §2.2.2 both say the approval call uses Basic auth with the store's **RMA Post Credentials**. They come from the Narvar Return & Exchange admin: **Settings → Advanced → RMA Post Credentials**. The IDD leaves the OIC lookup that should hold them as "TBD".
2. **Success is 201 Created with no body (W-D5),** according to the spec. There's no Narvar acknowledgement ID. **Proposal:** store the response's `X-Request-ID` header (every Narvar response carries one) in `RESPONSE_ID` / `NVAR_RESPONSE_ID`, and the HTTP status in `RESPONSE`. Confirm with the first real approval.
3. **Error format:** `{"status":"unauthorized"}` (401: the credential is refused) and `{"status":"forbidden"}` (403: an empty `Authorization` header, or a shop header that doesn't match the credential, see H1). The spec adds `{"status":"invalid_parameters","message":"…"}` (422) and `{"status":"Too Many Requests"}` (429).
4. **Rate limit:** 500 calls per window. The reset is given in seconds (44 s were left on the first call).
5. **Paging (INT1):** the list call returns `next_timestamp`; pass it as the next `updated_since`.
6. **Item identifiers:** Narvar items carry `sku` in the same `MS…` format as NetSuite, `item_id` (the Shopify line item ID) and Narvar's own `return_item_id`. Sending `item_sku` from NetSuite is enough; `item_id` is optional.
7. **Duplicate `call_reference_id`:** the spec says "we will ignore additional updates with the same ID". An older version of the spec says this applies only if the first call succeeded. What a repeat *returns* isn't documented; test T5 will show it.
8. **Store identifiers on a return record:** `retailer_name` = `hockey-monkey-us-staging`; `shopify_domain` = `hockey-monkey-us-staging.myshopify.com`, which is the value `X-Narvar-Shop-Domain` must carry (H1); and `narvar_retailer_moniker` = `hockey-monkey-staging`, the ID to quote to Narvar support.

## Staging returns available for the approval tests

These come from S1: one item each, quantity 1.

| RMA | Status | SKU | Suggested use |
|---|---|---|---|
| 77KWNE5 | delivered_to_retailer | MS2382461 | **Reserved for the end-to-end test** (ADW-only setup `E2E_TEST_SETUP_77KWNE5.sql`; the hand-made NetSuite RMA plan was dropped on 30 Nov) |
| XN8L8BX | initiated | MS2382461 | T1 `rejected`, then T5 (repeat) and T5c. Also shows whether Narvar accepts an approval before the return is delivered. |
| ALANXYA | on_its_way_to_retailer | MS2382447 | T2 `approved`, which **releases a refund** in the Shopify staging store |
| DAD9DYL, XN8L8BX, JAKBKDJ, PBG7GBY, WGK8KG5, 87A9AYG, YALMLGP | initiated | various | spares |

No return in this list has 2 or more units, so the partial-receipt test (T4) needs a new staging return first.

### Read-backs (before any write)

`GET /api/returns?rma_number=<rma>` (`narvar_poc.ps1 -Call R -Rma <rma>`) returns `{status, data:[one return]}`.

| RMA | `return_status` | SKU / `item_id` | `current_processing_state` | `refund_issued` |
|---|---|---|---|---|
| 77KWNE5 | delivered_to_retailer | MS2382461 / 50892938313785 | empty | false |
| ALANXYA | on_its_way_to_retailer | MS2382447 / 50893000179769 | empty | false |

## Run sheet for the approval tests

This order follows the independent review of the collection: 16 agents checked it against the IDD, the FLM and Narvar's public spec. The request bodies are in [poc-bodies/](../narvar-poc/poc-bodies). Each has its own UUID `call_reference_id`; T5 deliberately reuses T1's. Send **one call at a time**, and read the return back after every write.

**`call_reference_id`s (new on 1 Dec):** T1, T5 and T5c now carry **version 5** UUIDs, the format the prep sends under D-UUID. They were made in Python with `uuid.uuid5(uuid.NAMESPACE_URL, name)`:
- T1 (step 3): `83719389-96cb-5933-b707-195570445609`, name `urn:monkeysports:int2:poc:T1:XN8L8BX:2026-12-01`. It replaces 7aad5293-…, which went out on 30 Nov (step 3 status below).
- T5 (step 5): **the same `83719389-…` as T1, on purpose**, because step 5 tests a repeated ID. If T1's ID changes again, change T5's with it.
- T5c (step 6): `2ef25803-17a7-5ff7-81bd-6aae96b132ab`, name `urn:monkeysports:int2:poc:T5c:XN8L8BX:2026-12-01`. It replaces 379f9b38-… (a v4 UUID that was never sent), so every call on the real return uses v5.
- T6b, T7 and T2 keep their random v4 IDs (T6b's already went out twice on 30 Nov, as T6b and T6c, both 401). Apart from T1 and T5, no two bodies share an ID, and none matches a prep UUID (checked in ADW on 1 Dec against the 6 landed receipts and the 6 prep headers).

Every step below runs `& .\narvar_poc.ps1` from `INT2\narvar-poc\`.

| # | Arguments | Risk | Purpose |
|---|---|---|---|
| 0 | `-SavePost` | none | You paste the RMA Post Credentials (masked) |
| 1 | `-Call POST -BodyFile poc-bodies\T6b_unknown_rma.json` | none (fake RMA) | Proves the approval auth works; shows the "unknown RMA" error |
| 2 | `-Call POST -BodyFile poc-bodies\T7_invalid_status.json` | none (fake RMA) | Shows the validation error format (spec: 422 `invalid_parameters`) |
| 3 | `-Call POST -BodyFile poc-bodies\T1_reject_XN8L8BX.json` | rejects 1 line; no money moves | Success code, response headers, acknowledgement; whether an `initiated` return accepts approvals |
| 4 | `-Call R -Rma XN8L8BX`, then `-Call T0 -Rma XN8L8BX` (after 30–60 s) | none | Whether the rejection was *applied*, not just accepted |
| 5 | `-Call POST -BodyFile poc-bodies\T5_repeat_T1_same_id.json`, then step 4 again | repeat of step 3 | What Narvar returns for a repeated `call_reference_id`, and whether anything changes |
| 6 | `-Call POST -BodyFile poc-bodies\T5c_same_body_new_id.json`, then step 4 again | same rejection, new ID | Whether Narvar accepts a second approval call for the same return (multiple receipts per RMA) |
| 7 | **Team go-ahead first.** `-Call POST -BodyFile poc-bodies\T2_approve_ALANXYA.json`, then `-Call R`/`T0 -Rma ALANXYA`, and check the Shopify staging order | **releases a refund** in Shopify staging; no reversal is documented | Whether approval triggers the refund, and when. `auto_approve` defaults to false, so the return may not reach `approved` by itself. |
| 8 | Later: T4 partial receipt | needs a staging return with **2 units** | Spec: a mix of received and `not_received` lines puts the return into **Exception** (manual clean-up) unless `remove_not_received_items` is sent |

**Step 3 status (30 Nov; new ID on 1 Dec):** T1 was sent four times (T1, T1-A, T1-B and the Postman run P-T1). It got 401 each time and nothing changed. **T1 and T5 now have a fresh `call_reference_id`, and it is a version 5 UUID**, `83719389-96cb-5933-b707-195570445609`, so a successful retry also proves that Narvar accepts the v5 format the prep sends (D-UUID). Every approval so far got 401, so nothing has shown that yet. Keep this ID for the retry: don't swap in a random (v4) one. 7aad5293-… went out four times (T1, T1-A, T1-B and the Postman run P-T1, whose body was identical); Narvar most likely didn't record it on a 401, but a fresh ID removes the doubt. Don't reuse it.

**Keep out of these tests:** **77KWNE5**, which is reserved for the end-to-end run. Narvar staging has no return for the NetSuite test RMAs (orders HMUS-1090/1111/1112/1113), so a NetSuite RMA built by hand for 77KWNE5 was planned on 30 Nov and then dropped; the end-to-end test uses the ADW-only setup instead. **All the POC targets are returns INT1 has landed**, so tell INT1's owner before each write (HANDOFF §8.2).

**Capture from every call:** the script prints these and saves them under `%LOCALAPPDATA%\int2-narvar`.
- The send time, the `call_reference_id`, the status code and the full body.
- **All** response headers, including any ID that could serve as the acknowledgement.
- The rate-limit values.
- For every write, the read-back before and after: `return_status`, each item's `current_processing_state`, `refund_issued`.
- Any e-mail the test customer receives.

The Postman collection is superseded by the script for this POC. Postman web's Cloud Agent can't read Vault secrets, so it sends the token only when the value is pasted straight into the environment variable (done for the live run P-S1/P-T1). The workspace's T1 body was changed to match the 30 Nov `T1_reject_XN8L8BX.json` (ID 7aad5293-…) during that run and left unsaved. The review's suggested collection changes (pre-request scripts, extra read-back requests) are not applied.

## Next

1. **Blocker: a credential that Narvar accepts for approvals.** The team should:
   - Open the Narvar Return & Exchange admin for `hockey-monkey-us-staging` → **Settings → Advanced → RMA Post Credentials**. Compare the username there with the one in the OIC token and in Bitwarden (usernames only). A different username means this is the missing credential. The same username means it should be regenerated, then updated in OIC. **INT1 uses that token too** (its lookup NOTES call it the RMA Post Credentials), so regenerate it with INT1's owner and update INT1's row at the same time.
   - If a fresh credential still gets 401, ask Narvar support to enable approval calls for it. Quote the moniker `hockey-monkey-staging` and the `X-Request-ID`s of T1, T1-A and T1-B.

   Then run step 0 (`-SavePost`) and retry T1 with its fresh v5 ID, which is already in the body.
2. Run steps 1–6, each one confirmed before it's sent. Review the results with the team before step 7.
3. OIC: decided (D3). The worker reads the RMA Post Credentials from a `CONNECTION_CONFIG_LOOKUP` row `<store>.NVAR_POST`; add that row once the credentials exist.
4. When testing is done, run `narvar_poc.ps1 -Forget` and clear `narvarAuthorization` in the Postman environment, which has held the OIC token as a local value since the live run. Rotate the read token: it was pasted into a chat. INT1 uses it, so rotate it with INT1's owner.
