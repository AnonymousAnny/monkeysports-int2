/* =====================================================================
   INT2 - CALL_REFERENCE_UUID test (read-only: SELECT statements only)

   Checks NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.CALL_REFERENCE_UUID,
   the Narvar call_reference_id of an Item Receipt (decision D-UUID,
   2026-12-01): UUID version 5 (RFC 9562) in NAMESPACE_URL
   (6ba7b811-9dad-11d1-80b4-00c04fd430c8) with the name
     'urn:monkeysports:int2:itemreceipt:' || SRC_SYSTEM_ID || ':' || ID

   Run it AFTER compiling NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.sql:
     SQL Developer : Run Script (F5)
     PowerShell    : E:\MonkeySports\INT2\adw\run_sql.ps1 E:\MonkeySports\INT2\adw\prep\CALL_REFERENCE_UUID_TEST.sql
   Expected: every check PASS, last row TOTAL "21 passed, 0 failed".
   No DML and nothing is compiled: it changes no data.

   The expected UUIDs were computed in Python 3, independently of Oracle:
     import uuid
     for i in (29804, 30306, 31753, 31854, 31855, 34607):
         print(i, uuid.uuid5(uuid.NAMESPACE_URL,
                             f'urn:monkeysports:int2:itemreceipt:5318183-sb1.NS:{i}'))

   Checks
     P1-P2  package spec and body VALID; CALL_REFERENCE_UUID in the spec,
            DETERMINISTIC
     V1-V6  the 6 test receipts, called from SQL with the SRC_SYSTEM_ID and
            ID landed in NS_LAND_TRANSACTION (as the MERGE does) = Python
     F1-F6  format (REGEXP_LIKE): lower case 8-4-4-4-12, version 5,
            variant 10xx
     D1     6 receipts -> 6 different UUIDs
     S1     the same inputs typed as literals -> the same UUID (no land data)
     A1     the same internal ID in another NetSuite account -> another UUID
            (Python's)
     N1-N4  NULL handling: NULL or blank SRC_SYSTEM_ID, or NULL ID -> NULL
   The second query (INFO, not counted) shows each prep header's
   CALL_REFERENCE_ID now and the UUID its next prep gives it.
   ===================================================================== */

SET PAGESIZE 100
SET LINESIZE 220
COLUMN check_name FORMAT A80
COLUMN expected   FORMAT A36
COLUMN actual     FORMAT A36
COLUMN result     FORMAT A6

WITH
py_uuid (n, item_receipt_id, tranid, expected) AS (
    /* Python: uuid.uuid5(uuid.NAMESPACE_URL, 'urn:monkeysports:int2:itemreceipt:5318183-sb1.NS:<id>') */
    SELECT 1, 29804, 'IR0000107', 'ba67d5fc-ea1a-559e-8442-5dedfcc44b15' FROM dual UNION ALL
    SELECT 2, 30306, 'IR0000108', '1a063027-a08a-532e-bc19-de4b621745f9' FROM dual UNION ALL
    SELECT 3, 31753, 'IR0000112', '68304a97-b9cd-5a9a-ab41-1822c4bc09c8' FROM dual UNION ALL
    SELECT 4, 31854, 'IR0000114', '34b6f88e-df9e-5d97-a334-81e7d27cb6a5' FROM dual UNION ALL
    SELECT 5, 31855, 'IR0000115', '48b5f8a9-9920-5d88-90da-d47a1d5ccf94' FROM dual UNION ALL
    SELECT 6, 34607, 'IR0000120', 'cc769f2a-e98b-50fc-a2f5-122a0710eff3' FROM dual
),
cases (seq, label, check_name, p_src_system_id, p_item_receipt_id, expected) AS (
    /* V1-V6: the SRC_SYSTEM_ID and ID really landed for each test receipt */
    SELECT 10 + e.n, e.tranid,
           'V' || e.n || '  ' || e.tranid || '  ' || NVL(h.src_system_id, 'NOT LANDED')
                  || ' / ' || e.item_receipt_id || ' = Python',
           h.src_system_id, h.id, e.expected
    FROM   py_uuid e
    LEFT   JOIN ns90_ns_landing.ns_land_transaction h
           ON  h.id            = e.item_receipt_id
           AND h.recordtype    = 'itemreceipt'
           AND h.tgt_system_id = 'monkey-sports-sbx.ADW'
    UNION ALL
    SELECT 31, NULL, 'S1  literals 5318183-sb1.NS / 29804 = Python (no land data used)',
           '5318183-sb1.NS', 29804, 'ba67d5fc-ea1a-559e-8442-5dedfcc44b15' FROM dual UNION ALL
    SELECT 32, NULL, 'A1  other NetSuite account 5318183.NS / 29804 = Python (another UUID)',
           '5318183.NS',     29804, 'd1668f37-d930-5fe9-9bb5-c1568118d5ad' FROM dual UNION ALL
    SELECT 41, NULL, 'N1  NULL SRC_SYSTEM_ID -> NULL',           NULL,             29804, NULL FROM dual UNION ALL
    SELECT 42, NULL, 'N2  NULL item receipt ID -> NULL',         '5318183-sb1.NS', NULL,  NULL FROM dual UNION ALL
    SELECT 43, NULL, 'N3  both NULL -> NULL',                    NULL,             NULL,  NULL FROM dual UNION ALL
    SELECT 44, NULL, 'N4  blank SRC_SYSTEM_ID (spaces) -> NULL', '   ',            29804, NULL FROM dual
),
results AS (
    SELECT c.seq, c.label, c.check_name, c.expected,
           NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.call_reference_uuid(
               c.p_src_system_id, c.p_item_receipt_id) AS actual
    FROM   cases c
),
checks (seq, check_name, expected, actual, result) AS (
    /* P1-P2: the compiled package */
    SELECT 1, 'P1  package spec and body VALID', '2 VALID', COUNT(*) || ' VALID',
           CASE WHEN COUNT(*) = 2 THEN 'PASS' ELSE 'FAIL' END
    FROM   all_objects
    WHERE  owner       = 'NS90_NS_STAGING'
    AND    object_name = 'NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG'
    AND    object_type IN ('PACKAGE', 'PACKAGE BODY')
    AND    status      = 'VALID'
    UNION ALL
    SELECT 2, 'P2  CALL_REFERENCE_UUID declared in the spec, DETERMINISTIC', 'YES', NVL(MAX(deterministic), '(missing)'),
           CASE WHEN MAX(deterministic) = 'YES' THEN 'PASS' ELSE 'FAIL' END
    FROM   all_procedures
    WHERE  owner          = 'NS90_NS_STAGING'
    AND    object_name    = 'NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG'
    AND    procedure_name = 'CALL_REFERENCE_UUID'
    UNION ALL
    /* V, S, A, N: value = expected (NULL = NULL counts as equal) */
    SELECT r.seq, r.check_name, NVL(r.expected, '(null)'), NVL(r.actual, '(null)'),
           CASE WHEN DECODE(r.actual, r.expected, 1, 0) = 1 THEN 'PASS' ELSE 'FAIL' END
    FROM   results r
    UNION ALL
    /* F1-F6: canonical text, version 5, RFC variant */
    SELECT r.seq + 10, 'F' || (r.seq - 10) || '  ' || r.label || '  lower case 8-4-4-4-12, version 5, variant 10xx',
           'REGEXP_LIKE', NVL(r.actual, '(null)'),
           CASE WHEN REGEXP_LIKE(r.actual, '^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$', 'c')
                THEN 'PASS' ELSE 'FAIL' END
    FROM   results r
    WHERE  r.seq BETWEEN 11 AND 16
    UNION ALL
    /* D1: different receipts -> different UUIDs */
    SELECT 30, 'D1  6 test receipts -> 6 different UUIDs', '6 distinct', COUNT(DISTINCT r.actual) || ' distinct',
           CASE WHEN COUNT(DISTINCT r.actual) = 6 AND COUNT(*) = 6 THEN 'PASS' ELSE 'FAIL' END
    FROM   results r
    WHERE  r.seq BETWEEN 11 AND 16
)
SELECT check_name, expected, actual, result
FROM  (SELECT seq, check_name, expected, actual, result
       FROM   checks
       UNION ALL
       SELECT 99, 'TOTAL', COUNT(*) || ' checks',
              SUM(DECODE(result, 'PASS', 1, 0)) || ' passed, ' || SUM(DECODE(result, 'PASS', 0, 1)) || ' failed',
              CASE WHEN SUM(DECODE(result, 'PASS', 0, 1)) = 0 THEN 'PASS' ELSE 'FAIL' END
       FROM   checks)
ORDER  BY seq;


/* =====================================================================
   INFO (not counted): each prep header's CALL_REFERENCE_ID now, and the
   UUID it gets the next time its receipt is landed and prepared. Rows
   prepared before 2026-12-01 still hold the internal ID; a Success row
   keeps the value it was sent with.
   ===================================================================== */
COLUMN tranid            FORMAT A10
COLUMN src_system_id     FORMAT A16
COLUMN nvar_load_status  FORMAT A16
COLUMN call_reference_id FORMAT A36
COLUMN uuid_next_prep    FORMAT A36
COLUMN note              FORMAT A42
SELECT p.id, p.tranid, p.item_receipt_id, p.src_system_id, p.nvar_load_status,
       p.call_reference_id, p.uuid_next_prep,
       CASE WHEN p.call_reference_id = p.uuid_next_prep THEN 'already the UUID'
            WHEN p.nvar_load_status = 'Success'         THEN 'Success: keeps the value it was sent with'
            ELSE 'old value; UUID at the next prep'
       END AS note
FROM  (SELECT p.id, p.tranid, p.item_receipt_id, p.src_system_id, p.nvar_load_status, p.call_reference_id,
              NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.call_reference_uuid(
                  p.src_system_id, p.item_receipt_id) AS uuid_next_prep
       FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
       WHERE  p.tgt_system_id = 'monkey-sports-sbx.ADW') p
ORDER  BY p.item_receipt_id;
