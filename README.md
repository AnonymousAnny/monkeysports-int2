# MonkeySports INT2: NetSuite Item Receipt → Narvar Return Approval

When the warehouse receives a returned item in NetSuite (an Item Receipt created from an RMA), INT2 tells Narvar the outcome for each item, approved, rejected and so on, and Narvar then releases the Shopify refund or doesn't. It is built on the NS90 framework: Oracle Integration Cloud (OIC) moves the data, and Oracle Autonomous Data Warehouse (ADW) lands and prepares it.

**Status (1 Dec 2026):** release 1.0 is built and tested end to end in the dev environment. Go-live waits on two NetSuite line fields (disposition and reject reason).

| Start here | What it is |
|---|---|
| `HANDOFF.md` | Full context, current state, decisions, next steps |
| `AGENTS.md` | Entry point for AI coding agents |
| `INT2/docs/INT2_Flow_Overview.pptx` | Presentation of the flow, components and test evidence |
| `INT2/docs/` | Specs, build logs, test results, design notes |
| `INT2/adw/` | ADW SQL: prep and send packages, DDL, tests, saved results |
| `INT2/oic/` | Lookup exports and sample payloads |
| `INT2/narvar-poc/` | Narvar API proof-of-concept script, request bodies, Postman collection (reads only from a PC) |

Client documents, OIC exports and flow logs aren't in this repository (see `AGENTS.md`).
