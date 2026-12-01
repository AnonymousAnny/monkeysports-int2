-- Read-only blast-radius check to run right after T1 (and again after T2). SELECT only.
--   & E:\MonkeySports\INT2\adw\run_sql.ps1 E:\MonkeySports\INT2\adw\tests\L2_POSTRUN_BLAST_RADIUS.sql
-- Window: the last 45 minutes (DB time is UTC). Expect:
--   X1: only ItemReceipt versions from T1 (Ready -> Processing -> Success) plus SalesOrder 'Ready'
--       resets from the NS2MS_SalesOrder_Orchestrator schedule (every 15 min); no CustomerDeposit/CustomerRefund rows.
--   X2: one NS2NVAR_ItemReceipt_Orchestrator row, one NS_Extract_to_Land_ADW_Transaction and exactly one
--       NS_Extract_to_Land_ADW_TransactionLine row under its driver, one NS_Prepare_ADW_for_NVAR_ItemReceipt row,
--       and no ADW_Send_for_NVAR_* rows.
--   X3: rows landed in the window: only ItemReceipt / ItemReceiptLine keys under the T1 driver
--       (salesorder rows may appear under SalesOrder drivers only).
--   X4: no ItemReceipt watermark row.
SET PAGESIZE 500
SET LINESIZE 300
SET FEEDBACK ON
COLUMN vs FORMAT A20
COLUMN op FORMAT A3
COLUMN driver_data_domain FORMAT A18
COLUMN status FORMAT A12
COLUMN job_name FORMAT A44
COLUMN process_id FORMAT A24
COLUMN driver_id FORMAT A24
COLUMN job_status FORMAT A10
COLUMN st FORMAT A20
COLUMN key_domain FORMAT A36
COLUMN land_driver_id FORMAT A24
COLUMN drv_job FORMAT A36

PROMPT ==== X1: every dependent-row version in the window (all rows, no driver filter) ====
SELECT /*+ NO_PARALLEL */ TO_CHAR(versions_starttime, 'YYYY-MM-DD HH24:MI:SS') vs, versions_operation op, driver_data_domain, status, LENGTH(error_msg) err_len
FROM   ns90_gn_staging.gn_lookup_dependent_integrations VERSIONS BETWEEN SCN MINVALUE AND MAXVALUE
WHERE  versions_operation IS NOT NULL
AND    versions_starttime >= SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '45' MINUTE
ORDER  BY versions_startscn;

PROMPT ==== X2: audit rows started in the window, with the job that drove them ====
SELECT a.id, a.job_name, a.process_id, a.driver_id, d.job_name drv_job, a.job_status,
       TO_CHAR(a.job_start_datetime, 'YYYY-MM-DD HH24:MI:SS') st, a.src_record_count, a.tgt_success_record_count
FROM   ns90_system.ns90_job_audit a
LEFT   JOIN ns90_system.ns90_job_audit d ON d.process_id = a.driver_id
WHERE  a.job_start_datetime >= SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '45' MINUTE
ORDER  BY a.id;

PROMPT ==== X3: land rows (headers and lines) touched in the window, by key domain and driver job ====
SELECT 'header' what, REGEXP_SUBSTR(h.ns90_id, '^[^_]+') key_domain, h.land_driver_id, d.job_name drv_job, COUNT(*) n
FROM   ns90_ns_landing.ns_land_transaction h
LEFT   JOIN ns90_system.ns90_job_audit d ON d.process_id = h.land_driver_id
WHERE  h.land_datetime >= SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '45' MINUTE
OR     h.last_update_date >= SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '45' MINUTE
GROUP  BY REGEXP_SUBSTR(h.ns90_id, '^[^_]+'), h.land_driver_id, d.job_name
UNION ALL
SELECT 'line', REGEXP_SUBSTR(l.ns90_id, '^[^_]+'), l.land_driver_id, d.job_name, COUNT(*)
FROM   ns90_ns_landing.ns_land_transaction_line l
LEFT   JOIN ns90_system.ns90_job_audit d ON d.process_id = l.land_driver_id
WHERE  l.land_datetime >= SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '45' MINUTE
OR     l.last_update_date >= SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '45' MINUTE
GROUP  BY REGEXP_SUBSTR(l.ns90_id, '^[^_]+'), l.land_driver_id, d.job_name
ORDER  BY 1, 2;

PROMPT ==== X4: watermark rows for ItemReceipt (expect 0 while the override flags are on) ====
SELECT COUNT(*) itemreceipt_watermark_rows FROM ns90_system.ns90_execution_data WHERE UPPER(data_domain) LIKE '%ITEMRECEIPT%';

PROMPT ==== X5: eligible to send (must stay 0) ====
SELECT COUNT(*) AS eligible_to_send
FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
WHERE  p.tgt_system_id = 'monkey-sports-sbx.ADW'
AND   (   p.nvar_load_status = 'Ready to Sync'
       OR (p.nvar_load_status = 'Retry' AND (p.next_retry_date IS NULL OR p.next_retry_date <= SYS_EXTRACT_UTC(SYSTIMESTAMP)))
       OR (p.nvar_load_status = 'Processing' AND p.last_update_date < SYS_EXTRACT_UTC(SYSTIMESTAMP) - NUMTODSINTERVAL(120, 'MINUTE')));

