# MonkeySports (Myers-Holum): instructions for Claude

**At the start of every session, read `HANDOFF.md` in this folder before doing anything else** (then `AGENTS.md` and `INT2/docs/AGENT_LESSONS.md`). It holds the objective (INT2: NetSuite RMA item receipt → Narvar return approval), current state, next steps, environments, decisions and the file map. Before ending a session, update its *Current state*, *Next steps* and *Decisions* sections if anything changed.

Standing rules from the user (details in `HANDOFF.md` §4):
1. If an existing OIC integration needs a change, create a **new version** (01.00.0000 → 01.00.0001) and change that. Never edit the existing version. Activating it is the user's call.
2. Never type, reveal or store tokens, passwords or 2FA codes. The user enters them into masked prompts.
3. Ask before DDL or DML on real data, activating or running integrations, deleting anything, and changing shared connections or lookups.
4. Don't create new NetSuite test orders or RMAs; use the existing records.

Running SQL in the MHI ADW: `& E:\MonkeySports\INT2\adw\run_sql.ps1 <file.sql>` (SQLcl saved connection `mhi_adw`).
