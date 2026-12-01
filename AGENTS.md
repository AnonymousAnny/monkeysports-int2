# AGENTS.md: start here (for any AI coding agent)

This repository is the working record of **INT2** for the MonkeySports project (Myers-Holum): **NetSuite RMA Item Receipt → Narvar return approval**, built on the NS90 framework (Oracle Integration Cloud + Oracle Autonomous Data Warehouse). It holds the specs, SQL, test scripts, evidence, build logs and the handoff. The OIC integrations themselves live in OIC, not here.

## Read in this order
1. **`HANDOFF.md`**, the single source of truth. **§6 "Current state"** is the latest status; §4 has the standing rules; §8 the next steps and day log; §10 the decisions; §11 the file map; §12 the gotchas.
2. **`CLAUDE.md`**, the standing rules in short (they apply to every agent, not only Claude).
3. **`INT2/docs/AGENT_LESSONS.md`**, practical lessons for OIC, ADW and Narvar (read before touching OIC).
4. As needed:
   - `INT2/docs/OIC_BUILD_LOG.md`: every OIC change, including "Release 1.0" and the test runs.
   - `INT2/docs/L2_Fix_Dependent_Row_Reset.md`: the landing fix and test results.
   - `INT2/docs/INT2_Narvar_Worker_Build_Steps.md`: the send-side spec.
   - `INT2/docs/INT2_Narvar_POC_Results.md`: the Narvar API findings.
   - `INT2/docs/INT2_IDD_FLM_Corrections.md`: corrections to the client's design documents.
   - `INT2/docs/INT2_Writeback_Design.md`: the write-back design (decision Q1c).
   - `INT2/docs/INT2_Flow_Overview.pptx`: the presentation deck.

## Current state (summary; HANDOFF §6 is authoritative)
- **Release 1.0 (1 Dec 2026):** four integrations, each a single version 01.00.0000, active with Audit tracing. The landing schedule is not started.
  - `MS_DEV-NS90_NS2ADW`: `NS2NVAR_ItemReceipt_Orchestrator` (landing) and `NS_Prepare_ADW_for_NVAR_ItemReceipt` (prep).
  - `MS_DEV-NS90_ADW2NVAR`: `ADW_Send_for_NVAR_ItemReceipt_Orchestrator` (Public) and `ADW_Send_for_NVAR_ItemReceipt_Worker`, which uses INT2's own connection `NARVAR_APPROVAL_REST` and the store's `.NVAR` credential row.
- **Tested end to end:** landing → prep → send → Narvar (HTTP 200). Evidence is in `INT2/adw/tests/results/`.
- **Blocking go-live:** the NetSuite line fields for disposition and reject reason (N1/N2). Until they exist, every receipt is held. The other open items are in HANDOFF §6 and §8.
- **INT1** (Narvar return → NetSuite RMA) belongs to another team member. Don't change INT1 objects. INT2 reads the RMA fields INT1 writes.

## Rules for agents (from the user; details in HANDOFF §4)
- Never type, reveal or store tokens, passwords or 2FA codes; the user enters them. Never commit secrets.
- Ask before:
  - DDL or changes to real data;
  - activating or running integrations;
  - deleting anything;
  - changing shared connections or lookups;
  - any Narvar write. Each needs its own yes.
- Change an existing OIC integration only through a new version unless the user says otherwise. Activate with Audit tracing.
- Don't create new NetSuite test orders or RMAs; use the existing test records (HANDOFF §7).
- Before ending a session, update HANDOFF §6 (state), §8 (next steps) and §10 (decisions), then commit and push (`git push` to the private repo `AnonymousAnny/monkeysports-int2`). Never `git add` anything `.gitignore` excludes.

## Not in this repository (kept locally or in the client's systems)
- Client documents and raw exports (`reference/uploads/`: IDD, FLM, Excel extracts, OIC flow logs, CAR exports including the Stussy templates).
- The design-chat history (`reference/claude-ai-chat/`).
- The 1.0 rollback CARs and extracts (`INT2/docs/rollback/`).

They are excluded by `.gitignore` because they contain credentials (encrypted connection settings, NetSuite tokens in flow logs), client-confidential material or another client's code. Ask the project owner for them if needed. HANDOFF summarises what matters from them.

## Environments (no credentials here)
- **OIC:** dev instance `ns90-integrate-ms-dev-oic-axpt2edyuchy-or` (us-chicago-1); the projects are listed above plus `MS_DEV-NS90_COMMON` (shared).
- **ADW:** MHI ADW. SQL runs through `INT2/adw/run_sql.ps1` with a local SQLcl saved connection the owner sets up.
- **NetSuite:** sandbox 5318183-sb1.
- **Narvar:** staging store `hockey-monkey-us-staging`. Approvals only from OIC.
