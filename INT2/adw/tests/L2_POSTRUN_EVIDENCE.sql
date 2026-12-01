/* INT2 L2 test - extra post-run evidence (read-only: SELECT only, no package calls).
   Run after T1, after T2 (and for T2b), with:
     & E:\MonkeySports\INT2\adw\run_sql.ps1 <this file>
   Every time below is UTC (JOB_AUDIT and LAND_DATETIME come from OIC current-dateTime(),
   PREP_DATETIME / LAST_UPDATE_DATE from SYSTIMESTAMP (+00:00), VERSIONS_STARTTIME from the
   SCN map (UTC, about 3 s granularity)). OIC's UI shows IST = UTC + 05:30.
   "Run 1" = the newest NS2NVAR_ItemReceipt_Orchestrator job-audit row, "run 2" = the one before. */
SET PAGESIZE 500
SET LINESIZE 320
SET FEEDBACK ON
COLUMN rn FORMAT 99
COLUMN run_id FORMAT A24
COLUMN job_name FORMAT A40
COLUMN process_id FORMAT A24
COLUMN driver_id FORMAT A24
COLUMN job_status FORMAT A10
COLUMN js FORMAT A23
COLUMN je FORMAT A23
COLUMN msg FORMAT A70
COLUMN run_status FORMAT A10

PROMPT ==== X1: last 2 landing runs and every job-audit row each one drove (UTC) ====
WITH runs AS (
    SELECT process_id AS run_id, ROW_NUMBER() OVER (ORDER BY job_start_datetime DESC, id DESC) AS rn
    FROM   ns90_system.ns90_job_audit
    WHERE  job_name = 'NS2NVAR_ItemReceipt_Orchestrator')
SELECT r.rn, r.run_id, a.job_name, a.process_id, a.job_status,
       TO_CHAR(a.job_start_datetime, 'YYYY-MM-DD HH24:MI:SS.FF3') AS js,
       TO_CHAR(a.job_end_datetime,   'YYYY-MM-DD HH24:MI:SS.FF3') AS je,
       a.src_record_count AS src_n, a.tgt_success_record_count AS tgt_n,
       DBMS_LOB.SUBSTR(a.job_status_msg, 70, 1) AS msg
FROM   runs r
JOIN   ns90_system.ns90_job_audit a ON a.driver_id = r.run_id OR a.process_id = r.run_id
WHERE  r.rn <= 2
ORDER  BY r.rn, a.job_start_datetime, a.id;

PROMPT ==== X2: INT2 send integrations ever audited (must stay 0 rows) ====
SELECT job_name, process_id, driver_id, job_status, TO_CHAR(job_start_datetime, 'YYYY-MM-DD HH24:MI:SS') AS js
FROM   ns90_system.ns90_job_audit
WHERE  job_name LIKE 'ADW_Send_for_NVAR_ItemReceipt%'
ORDER  BY job_start_datetime;

PROMPT ==== X3: timing per run (seconds, UTC). Pass: wait_after_hdr_s >= 15, lines_before_prep = YES, landing_after_lines = YES ====
COLUMN hdr_pid FORMAT A24
COLUMN line_pid FORMAT A24
COLUMN prep_pid FORMAT A24
WITH runs AS (
    SELECT process_id AS run_id, job_start_datetime AS run_start, job_end_datetime AS run_end, job_status AS run_status,
           ROW_NUMBER() OVER (ORDER BY job_start_datetime DESC, id DESC) AS rn
    FROM   ns90_system.ns90_job_audit
    WHERE  job_name = 'NS2NVAR_ItemReceipt_Orchestrator'),
k AS (
    SELECT r.rn, r.run_id, r.run_status, r.run_start, r.run_end,
           COUNT(CASE WHEN a.job_name = 'NS_Extract_to_Land_ADW_Transaction'     THEN 1 END) AS n_hdr_jobs,
           COUNT(CASE WHEN a.job_name = 'NS_Extract_to_Land_ADW_TransactionLine' THEN 1 END) AS n_line_jobs,
           COUNT(CASE WHEN a.job_name = 'NS_Prepare_ADW_for_NVAR_ItemReceipt'    THEN 1 END) AS n_prep_jobs,
           MAX(CASE WHEN a.job_name = 'NS_Extract_to_Land_ADW_Transaction'     THEN a.process_id END)       AS hdr_pid,
           MAX(CASE WHEN a.job_name = 'NS_Extract_to_Land_ADW_Transaction'     THEN a.job_end_datetime END) AS hdr_end,
           MAX(CASE WHEN a.job_name = 'NS_Extract_to_Land_ADW_TransactionLine' THEN a.process_id END)       AS line_pid,
           MAX(CASE WHEN a.job_name = 'NS_Extract_to_Land_ADW_TransactionLine' THEN a.job_end_datetime END) AS line_end,
           MAX(CASE WHEN a.job_name = 'NS_Prepare_ADW_for_NVAR_ItemReceipt'    THEN a.process_id END)       AS prep_pid,
           MIN(CASE WHEN a.job_name = 'NS_Prepare_ADW_for_NVAR_ItemReceipt'    THEN a.job_start_datetime END) AS prep_start,
           MAX(CASE WHEN a.job_name = 'NS_Prepare_ADW_for_NVAR_ItemReceipt'    THEN a.job_status END)       AS prep_status
    FROM   runs r
    LEFT   JOIN ns90_system.ns90_job_audit a ON a.driver_id = r.run_id AND a.process_id <> r.run_id
    WHERE  r.rn <= 2
    GROUP  BY r.rn, r.run_id, r.run_status, r.run_start, r.run_end)
SELECT rn, run_id, run_status, n_hdr_jobs, n_line_jobs, n_prep_jobs, hdr_pid, line_pid, prep_pid, prep_status,
       ROUND(EXTRACT(DAY FROM (run_end - run_start)) * 86400 + EXTRACT(HOUR FROM (run_end - run_start)) * 3600
           + EXTRACT(MINUTE FROM (run_end - run_start)) * 60 + EXTRACT(SECOND FROM (run_end - run_start)), 1) AS run_s,
       ROUND(EXTRACT(DAY FROM (run_end - hdr_end)) * 86400 + EXTRACT(HOUR FROM (run_end - hdr_end)) * 3600
           + EXTRACT(MINUTE FROM (run_end - hdr_end)) * 60 + EXTRACT(SECOND FROM (run_end - hdr_end)), 1) AS wait_after_hdr_s,
       CASE WHEN line_end IS NULL OR prep_start IS NULL THEN 'n/a' WHEN line_end < prep_start THEN 'YES' ELSE 'NO' END AS lines_before_prep,
       CASE WHEN line_end IS NULL OR run_end IS NULL THEN 'n/a' WHEN line_end < run_end THEN 'YES' ELSE 'NO' END AS landing_after_lines
FROM   k ORDER BY rn;

PROMPT ==== X4: prep headers vs the newest run. Pass: 6 rows Hold, every *_ok = Y, recv = from_run, wid NULL, rc 0 ====
COLUMN tranid FORMAT A10
COLUMN st FORMAT A8
COLUMN wid FORMAT A6
COLUMN pdt FORMAT A23
COLUMN reason FORMAT A60
WITH run AS (
    SELECT process_id AS run_id FROM ns90_system.ns90_job_audit
    WHERE  job_name = 'NS2NVAR_ItemReceipt_Orchestrator'
    ORDER  BY job_start_datetime DESC, id DESC FETCH FIRST 1 ROW ONLY),
kids AS (
    SELECT MAX(CASE WHEN job_name = 'NS_Extract_to_Land_ADW_Transaction'  THEN process_id END) AS hdr_pid,
           MAX(CASE WHEN job_name = 'NS_Prepare_ADW_for_NVAR_ItemReceipt' THEN process_id END) AS prep_pid
    FROM   ns90_system.ns90_job_audit WHERE driver_id = (SELECT run_id FROM run)),
py (item_receipt_id, uuid) AS (   /* Python uuid5 values, CALL_REFERENCE_UUID_TEST.sql lines 48-53 */
    SELECT 29804, 'ba67d5fc-ea1a-559e-8442-5dedfcc44b15' FROM dual UNION ALL
    SELECT 30306, '1a063027-a08a-532e-bc19-de4b621745f9' FROM dual UNION ALL
    SELECT 31753, '68304a97-b9cd-5a9a-ab41-1822c4bc09c8' FROM dual UNION ALL
    SELECT 31854, '34b6f88e-df9e-5d97-a334-81e7d27cb6a5' FROM dual UNION ALL
    SELECT 31855, '48b5f8a9-9920-5d88-90da-d47a1d5ccf94' FROM dual UNION ALL
    SELECT 34607, 'cc769f2a-e98b-50fc-a2f5-122a0710eff3' FROM dual),
pl AS (   /* RECEIVED prep lines and whether each one was built from a land line this run landed */
    SELECT l.header_id, COUNT(*) AS recv,
           SUM(CASE WHEN ll.land_driver_id = (SELECT run_id FROM run) AND l.land_process_id = ll.land_process_id THEN 1 ELSE 0 END) AS from_run,
           COUNT(l.status) AS with_status,
           SUM(CASE WHEN ll.land_datetime < p2.prep_datetime THEN 1 ELSE 0 END) AS landed_before_prep
    FROM   ns90_nvar_prepared.nvar_prep_item_receipt_line l
    JOIN   ns90_nvar_prepared.nvar_prep_item_receipt p2 ON p2.id = l.header_id
    LEFT   JOIN ns90_ns_landing.ns_land_transaction_line ll ON ll.ns90_id = l.external_id
    WHERE  l.line_source = 'RECEIVED'
    GROUP  BY l.header_id)
SELECT p.item_receipt_id, p.tranid, p.nvar_load_status AS st,
       CASE WHEN p.prep_driver_id  = (SELECT run_id FROM run) THEN 'Y' ELSE 'N' END AS prep_drv_ok,
       CASE WHEN p.land_driver_id  = (SELECT run_id FROM run) THEN 'Y' ELSE 'N' END AS land_drv_ok,
       CASE WHEN p.prep_process_id = kids.prep_pid THEN 'Y' ELSE 'N' END AS prep_pid_ok,
       CASE WHEN p.land_process_id = kids.hdr_pid  THEN 'Y' ELSE 'N' END AS hdr_pid_ok,
       CASE WHEN py.uuid IS NULL THEN 'n/a' WHEN p.call_reference_id = py.uuid THEN 'Y' ELSE 'N' END AS uuid_ok,
       pl.recv, pl.from_run, pl.landed_before_prep, pl.with_status,
       p.nvar_load_worker_id AS wid, p.retry_count AS rc,
       TO_CHAR(p.prep_datetime, 'YYYY-MM-DD HH24:MI:SS.FF3') AS pdt,
       DBMS_LOB.SUBSTR(p.nvar_load_error_msg, 60, 1) AS reason
FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
CROSS  JOIN kids
LEFT   JOIN py ON py.item_receipt_id = p.item_receipt_id
LEFT   JOIN pl ON pl.header_id = p.id
WHERE  p.tgt_system_id = 'monkey-sports-sbx.ADW'
ORDER  BY p.item_receipt_id;

PROMPT ==== X5: query D with SCN and XID, 90-minute window (expect one Ready > Processing > Success cycle per page per run, nothing else) ====
COLUMN vst FORMAT A20
COLUMN vet FORMAT A20
COLUMN xid FORMAT A16
COLUMN op FORMAT A2
COLUMN status FORMAT A12
COLUMN err FORMAT A50
SELECT TO_CHAR(versions_starttime, 'YYYY-MM-DD HH24:MI:SS') AS vst, versions_startscn,
       TO_CHAR(versions_endtime, 'YYYY-MM-DD HH24:MI:SS') AS vet, RAWTOHEX(versions_xid) AS xid,
       versions_operation AS op, status, is_active, SUBSTR(error_msg, 1, 50) AS err
FROM   ns90_gn_staging.gn_lookup_dependent_integrations
       VERSIONS BETWEEN TIMESTAMP SYSTIMESTAMP - INTERVAL '90' MINUTE AND SYSTIMESTAMP
WHERE  driver_data_domain = 'ItemReceipt'
ORDER  BY versions_startscn NULLS FIRST;

PROMPT ==== X6: watermark untouched (sc14 must stay false while the override is on): expect 0 ====
SELECT COUNT(*) AS itemreceipt_watermark_rows FROM ns90_system.ns90_execution_data WHERE data_domain = 'ItemReceipt';

PROMPT ==== X7: T2b without the package: call_reference_id recomputed in plain SQL (RFC 9562 v5) and vs Python ====
COLUMN crid FORMAT A36
COLUMN sql_uuid FORMAT A36
COLUMN py_uuid FORMAT A36
WITH py (item_receipt_id, uuid) AS (
    SELECT 29804, 'ba67d5fc-ea1a-559e-8442-5dedfcc44b15' FROM dual UNION ALL
    SELECT 30306, '1a063027-a08a-532e-bc19-de4b621745f9' FROM dual UNION ALL
    SELECT 31753, '68304a97-b9cd-5a9a-ab41-1822c4bc09c8' FROM dual UNION ALL
    SELECT 31854, '34b6f88e-df9e-5d97-a334-81e7d27cb6a5' FROM dual UNION ALL
    SELECT 31855, '48b5f8a9-9920-5d88-90da-d47a1d5ccf94' FROM dual UNION ALL
    SELECT 34607, 'cc769f2a-e98b-50fc-a2f5-122a0710eff3' FROM dual),
h AS (
    SELECT p.item_receipt_id, p.tranid, p.nvar_load_status, p.call_reference_id,
           LOWER(RAWTOHEX(STANDARD_HASH(HEXTORAW('6BA7B8119DAD11D180B400C04FD430C8'
                  || RAWTOHEX('urn:monkeysports:int2:itemreceipt:' || p.src_system_id || ':' || TO_CHAR(p.item_receipt_id))), 'SHA1'))) AS hx
    FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
    WHERE  p.tgt_system_id = 'monkey-sports-sbx.ADW')
SELECT u.item_receipt_id, u.tranid, u.st, u.crid, u.sql_uuid, u.py_uuid,
       CASE WHEN u.crid = u.sql_uuid AND (u.py_uuid IS NULL OR u.crid = u.py_uuid) THEN 'PASS' ELSE 'FAIL' END AS t2b
FROM  (SELECT h.item_receipt_id, h.tranid, h.nvar_load_status AS st, h.call_reference_id AS crid,
              SUBSTR(hx, 1, 8) || '-' || SUBSTR(hx, 9, 4) || '-5' || SUBSTR(hx, 14, 3) || '-'
              || SUBSTR('89ab', MOD(INSTR('0123456789abcdef', SUBSTR(hx, 17, 1)) - 1, 4) + 1, 1) || SUBSTR(hx, 18, 3)
              || '-' || SUBSTR(hx, 21, 12) AS sql_uuid,
              py.uuid AS py_uuid
       FROM   h LEFT JOIN py ON py.item_receipt_id = h.item_receipt_id) u
ORDER  BY u.item_receipt_id;
