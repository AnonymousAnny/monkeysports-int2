-- L2 test baseline (read-only). Run before T1, after T1 and after T2:
--   & E:\MonkeySports\INT2\adw\run_sql.ps1 E:\MonkeySports\INT2\adw\tests\L2_P0_BASELINE.sql
-- Queries P0, B and D come from INT2\docs\L2_Fix_Dependent_Row_Reset.md.
SET PAGESIZE 200
SET LINESIZE 250
COLUMN parent_data_domain FORMAT A22
COLUMN data_domain        FORMAT A22
COLUMN src_system_id      FORMAT A26
COLUMN tgt_system_id      FORMAT A26
COLUMN status             FORMAT A12
COLUMN is_active          FORMAT A6
COLUMN integration_code   FORMAT A40
COLUMN nvar_load_status   FORMAT A16
COLUMN what               FORMAT A8
COLUMN land_driver_id     FORMAT A40
COLUMN versions_operation FORMAT A4

PROMPT ==== P0: dependent-integration row (expect exactly 1 row) ====
SELECT parent_data_domain, data_domain, src_system_id, tgt_system_id, status, is_active, integration_code
FROM   ns90_gn_staging.gn_lookup_dependent_integrations
WHERE  driver_data_domain = 'ItemReceipt';

PROMPT ==== E0: eligible to send (same rule as GET_ELIGIBLE_COUNT; must be 0) ====
SELECT COUNT(*) AS eligible_to_send
FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
WHERE  p.tgt_system_id = 'monkey-sports-sbx.ADW'
AND   (   p.nvar_load_status = 'Ready to Sync'
       OR (p.nvar_load_status = 'Retry'
           AND (p.next_retry_date IS NULL OR p.next_retry_date <= SYS_EXTRACT_UTC(SYSTIMESTAMP)))
       OR (p.nvar_load_status = 'Processing'
           AND p.last_update_date < SYS_EXTRACT_UTC(SYSTIMESTAMP) - NUMTODSINTERVAL(120, 'MINUTE')));  -- c_stale_minutes = 120

PROMPT ==== S0: prep headers by status ====
SELECT nvar_load_status, COUNT(*) n, MAX(last_update_date) last_update_utc
FROM   ns90_nvar_prepared.nvar_prep_item_receipt
WHERE  tgt_system_id = 'monkey-sports-sbx.ADW'
GROUP  BY nvar_load_status
ORDER  BY 1;

PROMPT ==== B: headers and lines landed per run (6 test receipts) ====
SELECT 'headers' what, land_driver_id, COUNT(*) n, MIN(land_datetime) first_landed, MAX(land_datetime) last_landed
FROM   ns90_ns_landing.ns_land_transaction
WHERE  recordtype = 'itemreceipt' AND tgt_system_id = 'monkey-sports-sbx.ADW'
AND    id IN (29804, 30306, 31753, 31854, 31855, 34607)
GROUP  BY land_driver_id
UNION ALL
SELECT 'lines', land_driver_id, COUNT(*), MIN(land_datetime), MAX(land_datetime)
FROM   ns90_ns_landing.ns_land_transaction_line
WHERE  tgt_system_id = 'monkey-sports-sbx.ADW' AND transaction IN (29804, 30306, 31753, 31854, 31855, 34607)
GROUP  BY land_driver_id ORDER BY 1, 2;

PROMPT ==== B2: other item receipts landed (not the 6 test receipts) ====
-- The override window is open-ended (OVERRIDDEN_LAST_SUCCESS_DATETIME = 2026-11-09, no end date),
-- so a run also lands any newer receipt against a Return Authorization (e.g. INT1's RAs). Expect 0 rows on 1 Dec.
SELECT land_driver_id, COUNT(*) n, MIN(id) min_id, MAX(id) max_id, MAX(land_datetime) last_landed
FROM   ns90_ns_landing.ns_land_transaction
WHERE  recordtype = 'itemreceipt' AND tgt_system_id = 'monkey-sports-sbx.ADW'
AND    id NOT IN (29804, 30306, 31753, 31854, 31855, 34607)
GROUP  BY land_driver_id;

PROMPT ==== R: prep run per receipt (after L3, prep_driver_id = landing instance ID; status must stay Hold) ====
COLUMN prep_driver_id  FORMAT A26
COLUMN call_reference_id FORMAT A36
COLUMN tranid FORMAT A10
SELECT p.item_receipt_id, p.tranid, p.nvar_load_status, p.prep_driver_id, p.prep_datetime,
       p.land_driver_id, p.call_reference_id
FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
WHERE  p.tgt_system_id = 'monkey-sports-sbx.ADW'
ORDER  BY p.item_receipt_id;

PROMPT ==== H: landing headers' prep status (Success after a prep run) ====
COLUMN prep_status FORMAT A12
SELECT h.id, h.tranid, h.prep_status, h.land_driver_id, h.last_update_date
FROM   ns90_ns_landing.ns_land_transaction h
WHERE  h.recordtype = 'itemreceipt' AND h.tgt_system_id = 'monkey-sports-sbx.ADW'
ORDER  BY h.id;

PROMPT ==== D: status changes on the dependent row, last 30 minutes ====
SELECT versions_starttime, versions_operation, status
FROM   ns90_gn_staging.gn_lookup_dependent_integrations
       VERSIONS BETWEEN TIMESTAMP SYSTIMESTAMP - INTERVAL '30' MINUTE AND SYSTIMESTAMP
WHERE  driver_data_domain = 'ItemReceipt'
ORDER  BY versions_startscn NULLS FIRST;
