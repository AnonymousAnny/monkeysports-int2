# Lessons learned for agents working on INT2 (OIC, ADW, Narvar)

Practical knowledge collected while building INT2. Read with `HANDOFF.md` §12 (gotchas). Never print or store tokens, passwords or 2FA codes; the user types those themselves.

## User rules about OIC
- **Versions.** The default is: when an existing integration needs a change, create a new version and change that. On 1 Dec 2026 the user released everything as a single 01.00.0000 per integration; future changes again go into a new version. Activating anything is the user's call.
- **Tracing.** Activate every integration with **Audit** tracing (FTP file-handling flows with **Debug**). If a payload carries a token, say that Audit keeps it 8 days, but follow the rule, and never open those payload events.
- **Approvals across sessions.** OIC writes (activate, delete, run, edit in place) need the user's yes *in the session that does them*; an approval relayed from another session is refused by the permission check.

## OIC Gen3 (MonkeySports dev instance)
- **Tracing levels.** Production records activities (and invoke/logger/wait events inside loops) but no payloads, kept 32 days. Audit also stores trigger and invoke wire payloads, kept 8 days. Debug stores everything. Logger messages set to "Always" are stored at every level; the landing logger `lg2` writes the NetSuite request including its token (to be removed before go-live).
- **Read-only extracts when export is blocked.** Integration export returns 404 ("restricted to feature oic.console.export_intg_from_project") and project export returns 500 for this account. Exporting by hand from the UI works. The read-only route, as same-origin XHR from the logged-in OIC tab (header `X-OCI-Splat-CSRF: 1`, query `integrationInstance=<instance>`):
  1. `POST /ic/api/integration/v1/projects/{proj}/integrations/{CODE}%7C{ver}/workspace?lock=false`, body `{}`, returns `workspaceId` (no lock).
  2. `GET …/workspace/{id}/blueprint` returns the flow JSON.
  3. For each map: `POST …/blueprint/transformers/{mId}/prepare` with `{"readonly":true}`, then `POST /ic/api/integration/v1/webmapper/jetmapper/fetchXSLDoc?stateId=jetmapperRest1` (text/plain body with `xslURI`, `stateInfoURI`, empty custom-function arrays) returns the XSLT.
- **Blind spots in extracts.** Neither the blueprint nor the map XSLT shows *which integration a Local Integration invoke targets* or *which ADW package/procedure an ADW invoke calls*. A cloned template kept Stussy's `NS2LOOP_…` package and only failed at the first live run. Check these in **View** mode (invoke → View → Next) or in a CAR's `*_REQUEST.jca`. When reading a JCA, print only SchemaName, PackageName, ProcedureName and SqlString, because it also holds an encrypted ConnectionString and a csf key.
- **Activation gates calls.** The Integration (local) action only lists ACTIVE targets, and calls across projects need the target's scope **Public**. A "Create new version" copy can come out Private; switch it back before activating.
- **Version pinning.** A caller's map can pin `ConnectivityProperties … version`. Prep pins the orchestrator at `01.00.0000`, so keep that version number for the orchestrator.
- **Editor workarounds:**
  - Typed `dvm:sharedLookupValue(...)` needs a `dvm` namespace. Never use the Map Lookup wizard on `CONNECTION_CONFIG_LOOKUP`, because its column step previews the rows (tokens). Instead start from `lookupValue` on a harmless lookup, save, then edit the text.
  - Drag-and-drop in the mapper works with scripted `DragEvent`s that share one `DataTransfer`.
  - The mapper code view is CodeMirror 5.
  - Typed input is unreliable when two agents drive the same Chrome; set values with the native setter plus input/change events, then re-read through the API.
- **Route conditions** rewritten in developer view can keep a stale display text; re-open the route in the builder and check through the blueprint API.

## Oracle ADW (MHI ADW)
- Run SQL with `INT2\adw\run_sql.ps1 <file.sql>` (SQLcl saved connection `mhi_adw`; SQLcl needs piped stdin). Read-only queries are fine. Ask the user before DDL or changes to real data.
- The medium service has **parallel DML enabled**. Use `/*+ NO_PARALLEL DISABLE_PARALLEL_DML */` on DML that is followed by reads in the same transaction (ORA-12838, ORA-12860), and commit between child and parent deletes.
- DB times are UTC; sessions and the OIC UI show IST (UTC+5:30).
- Don't run flashback `VERSIONS` queries on the `NS90_NS_LANDING` tables: one raised ORA-00600. Flashback on `GN_LOOKUP_DEPENDENT_INTEGRATIONS` works.

## Narvar
- The approval API (`POST /merchant/returns/approval`) accepts calls **only from OIC's whitelisted outbound IPs**. Calls from a PC or Postman get 401 whatever the credential. GET reads work from anywhere.
- A successful approval returns **200** (the spec says 201) with `X-Request-ID`. A repeat with the same `call_reference_id` returns 200 and changes nothing. An unknown RMA returns 404 `{"status":"exception","errors":"Unable to find RMA"}`.
- Every Narvar write needs the user's explicit yes. Returns that INT1 has landed (e.g. 77KWNE5) also need INT1's owner informed first.
