/* =====================================================================
   INT2 end-to-end SEND test - ADW-only setup (TEST WORKAROUND, undo after testing)

   Points the existing prep row for IR0000107 at the Narvar staging return 77KWNE5 (order #1075,
   delivered_to_retailer, SKU MS2382461). NetSuite is not touched; landing and prep were already
   tested separately. The prep header is found by its TRANID and EXTERNAL_ID, and its one line by
   the line's EXTERNAL_ID, never by row IDs (header ID 3 and line ID 7 on 30 Nov): a re-prep, such
   as the L2 test, keeps the header ID but re-inserts the lines under new IDs.
     prep header  5318183-sb1.NS.ItemReceipt_29804_monkey-sports-sbx.ADW       (TRANID IR0000107)
     prep line    5318183-sb1.NS.ItemReceiptLine_29804_1_monkey-sports-sbx.ADW  (RECEIVED)

   WHEN: only after the L2 test, and right before starting ADW_Send_for_NVAR_ItemReceipt_Orchestrator.
   Never before a landing run: a landing or prep run in between either rebuilds this row from
   NetSuite data (undoing the setup) or, through prep 01.00.0001, starts the send early.
   Do not run PREP_TO_NVAR_ITEM_RECEIPT_PKG_TEST.sql in between either: Run Script (F5) runs its
   section 2, which claims this row and marks it Success without calling Narvar (its section 4
   resets it).
   INT1 has landed 77KWNE5, so tell INT1's owner first (HANDOFF section 8.2).

   BEFORE: - the worker is built in OIC;
           - the store's RMA Post Credentials are in CONNECTION_CONFIG_LOOKUP (row
             hockey-monkey-us-staging.NVAR_POST, per the worker build);
           - choose the line status below: 'approved' releases the $369.99 refund on Shopify staging
             order #1075; 'rejected' moves no money. Choose once: Narvar ignores a repeated
             call_reference_id, so after it accepts this receipt's UUID a second run (e.g. approved
             after rejected) is ignored.

   Values before this script (30 Nov 2026; the L2 re-prep should give the same, apart from the
   UUID and the new line ID): header = Hold, rma_number/store/shop_domain empty, call_reference_id
   29804 (the IR internal ID, from before D-UUID); line = RECEIVED, item_sku MS1499201, quantity 1,
   status empty. Section 1 sets call_reference_id to the receipt's UUIDv5
   ba67d5fc-ea1a-559e-8442-5dedfcc44b15, the value the prep gives it since D-UUID (1 Dec 2026).
   ===================================================================== */

define LINE_STATUS = 'rejected'

/* ---------------------------------------------------------------------
   1. Setup, in one transaction: it commits only when every check passes,
      otherwise it raises ORA-20000 "STOP: ..." and changes nothing.
      - exactly 1 prep header for IR0000107 (Hold or Ready to Sync, target
        monkey-sports-sbx.ADW) with exactly 1 line to send: the line above
        (RECEIVED, quantity 1)
      - call_reference_id comes from the compiled prep function, never a
        literal. Expected: ba67d5fc-ea1a-559e-8442-5dedfcc44b15 (Python:
        uuid5(NAMESPACE_URL, 'urn:monkeysports:int2:itemreceipt:5318183-sb1.NS:29804'))
      - before the commit the header must hold a UUIDv5 and be the only
        row eligible for the send
   --------------------------------------------------------------------- */
SET SERVEROUTPUT ON
DECLARE
    c_header_ext CONSTANT VARCHAR2(100) := '5318183-sb1.NS.ItemReceipt_29804_monkey-sports-sbx.ADW';
    c_line_ext   CONSTANT VARCHAR2(100) := '5318183-sb1.NS.ItemReceiptLine_29804_1_monkey-sports-sbx.ADW';
    c_tgt        CONSTANT VARCHAR2(100) := 'monkey-sports-sbx.ADW';
    c_status     CONSTANT VARCHAR2(50)  := '&LINE_STATUS';
    v_header_id  NUMBER;
    v_line_id    NUMBER;
    v_count      NUMBER;
    v_uuid       VARCHAR2(100);
BEGIN
    IF c_status IS NULL OR c_status NOT IN ('rejected', 'approved') THEN
        RAISE_APPLICATION_ERROR(-20000, 'STOP: LINE_STATUS must be rejected or approved, not "'
            || c_status || '". Nothing changed.');
    END IF;

    SELECT COUNT(*), MAX(id)
    INTO   v_count, v_header_id
    FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
    WHERE  tranid = 'IR0000107'
    OR     external_id = c_header_ext;

    IF v_count <> 1 THEN
        RAISE_APPLICATION_ERROR(-20000, 'STOP: ' || v_count
            || ' prep headers for IR0000107 (expect 1). Nothing changed.');
    END IF;

    /* the lines the worker would send (quantity > 0): exactly 1, the expected one */
    SELECT COUNT(*),
           MAX(CASE WHEN external_id = c_line_ext AND line_source = 'RECEIVED' AND quantity = 1 THEN id END)
    INTO   v_count, v_line_id
    FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
    WHERE  header_id = v_header_id
    AND    NVL(quantity, 0) > 0;

    IF v_count <> 1 OR v_line_id IS NULL THEN
        RAISE_APPLICATION_ERROR(-20000, 'STOP: prep header ' || v_header_id || ' has ' || v_count
            || ' line(s) to send; expect only ' || c_line_ext || ' (RECEIVED, quantity 1). Nothing changed.');
    END IF;

    UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
    SET    rma_number          = '77KWNE5',
           store_name          = 'hockey-monkey-us-staging',
           shop_domain         = 'hockey-monkey-us-staging.myshopify.com',
           /* D-UUID, never 29804: expect ba67d5fc-ea1a-559e-8442-5dedfcc44b15 */
           call_reference_id   = NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.call_reference_uuid(src_system_id, item_receipt_id),
           nvar_load_status    = 'Ready to Sync',
           nvar_load_error_msg = NULL,
           retry_count         = 0,
           next_retry_date     = NULL,
           nvar_load_worker_id = NULL,
           comments            = 'TEST WORKAROUND 2026-11-30: pointed at Narvar 77KWNE5 / MS2382461 for the E2E send test',
           last_update_date    = SYS_EXTRACT_UTC(SYSTIMESTAMP)
    WHERE  id = v_header_id
    AND    external_id = c_header_ext
    AND    tranid = 'IR0000107'
    AND    tgt_system_id = c_tgt
    AND    nvar_load_status IN ('Hold', 'Ready to Sync');

    IF SQL%ROWCOUNT <> 1 THEN
        RAISE_APPLICATION_ERROR(-20000, 'STOP: prep header ' || v_header_id || ' not updated: it must be '
            || c_header_ext || ' for ' || c_tgt || ', Hold or Ready to Sync. Nothing changed.');
    END IF;

    UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
    SET    item_sku         = 'MS2382461',
           status           = c_status,
           last_update_date = SYS_EXTRACT_UTC(SYSTIMESTAMP)
    WHERE  id = v_line_id
    AND    header_id = v_header_id
    AND    external_id = c_line_ext;

    IF SQL%ROWCOUNT <> 1 THEN
        RAISE_APPLICATION_ERROR(-20000, 'STOP: line ' || c_line_ext || ' not updated. Nothing changed.');
    END IF;

    /* before the commit: the header holds a UUIDv5 (not 29804) and is the only eligible row */
    SELECT call_reference_id
    INTO   v_uuid
    FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
    WHERE  id = v_header_id;

    IF v_uuid IS NULL
       OR NOT REGEXP_LIKE(v_uuid, '^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$', 'c') THEN
        RAISE_APPLICATION_ERROR(-20000, 'STOP: call_reference_id "' || v_uuid || '" is not a UUIDv5. Nothing changed.');
    END IF;

    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.GET_ELIGIBLE_COUNT(c_tgt, v_count);
    IF v_count <> 1 THEN
        RAISE_APPLICATION_ERROR(-20000, 'STOP: ' || v_count || ' rows would be eligible for ' || c_tgt
            || ' (expect only IR0000107) and the send takes them all. Nothing changed.');
    END IF;

    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Setup done: prep header ' || v_header_id || ' (IR0000107) Ready to Sync, call_reference_id '
        || v_uuid || '; line ' || v_line_id || ' = MS2382461 x 1, ' || c_status || '.');
EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        RAISE;
END;
/


/* ---------------------------------------------------------------------
   2. Check (read-only): exactly 1 eligible row, the JSON the worker will
      send, and READY / STOP. Start the send only when the last query
      ends with READY.
   --------------------------------------------------------------------- */
SET SERVEROUTPUT ON
DECLARE
    v_count NUMBER;
BEGIN
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.GET_ELIGIBLE_COUNT('monkey-sports-sbx.ADW', v_count);
    DBMS_OUTPUT.PUT_LINE('Eligible rows for monkey-sports-sbx.ADW: ' || v_count || ' (expect 1)');
END;
/

-- show the whole payload: the default LONG 80 cuts it inside call_reference_id and hides the items
SET LONG 4000
SELECT p.id, p.tranid, p.nvar_load_status,
       LOWER(TRIM(p.store_name)) || '.NVAR' AS connection_system_id,
       JSON_OBJECT(
           'rma_number'        VALUE p.rma_number,
           'call_reference_id' VALUE p.call_reference_id,
           'items'             VALUE (
               SELECT JSON_ARRAYAGG(
                          JSON_OBJECT('item_sku' VALUE l.item_sku,
                                      'item_id'  VALUE l.narvar_item_id,
                                      'quantity' VALUE l.quantity,
                                      'status'   VALUE l.status
                                      ABSENT ON NULL)
                          RETURNING CLOB)
               FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE l
               WHERE  l.header_id = p.id AND NVL(l.quantity, 0) > 0)
           FORMAT JSON RETURNING CLOB) AS narvar_payload
FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT p
WHERE  p.external_id = '5318183-sb1.NS.ItemReceipt_29804_monkey-sports-sbx.ADW';

/* READY / STOP: every check must PASS. H3 is the UUID check: call_reference_id
   must be the receipt's UUIDv5 from the prep function
   (ba67d5fc-ea1a-559e-8442-5dedfcc44b15), never 29804. The line is found
   through the header, never by line ID. */
COLUMN check_name FORMAT A90
COLUMN actual     FORMAT A66
COLUMN result     FORMAT A28
WITH
hdr AS (
    SELECT p.id, p.external_id, p.tgt_system_id, p.nvar_load_status, p.rma_number, p.store_name,
           p.shop_domain, p.call_reference_id,
           NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.call_reference_uuid(
               p.src_system_id, p.item_receipt_id) AS receipt_uuid
    FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT p
    WHERE  p.tranid = 'IR0000107'
    OR     p.external_id = '5318183-sb1.NS.ItemReceipt_29804_monkey-sports-sbx.ADW'
),
lin AS (
    SELECT l.external_id, l.line_source, l.item_sku, l.quantity, l.status
    FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE l
    WHERE  l.header_id IN (SELECT h.id FROM hdr h)
    AND    NVL(l.quantity, 0) > 0
),
checks (seq, check_name, actual, result) AS (
    SELECT 1, 'H1  exactly 1 prep header for IR0000107, with the EXTERNAL_ID above',
           COUNT(*) || ' found: ' || MAX(external_id),
           CASE WHEN COUNT(*) = 1
                 AND MAX(external_id) = '5318183-sb1.NS.ItemReceipt_29804_monkey-sports-sbx.ADW'
                THEN 'PASS' ELSE 'FAIL' END
    FROM   hdr
    UNION ALL
    SELECT 2, 'H2  Ready to Sync for monkey-sports-sbx.ADW, rma 77KWNE5, store hockey-monkey-us-staging',
           MAX(nvar_load_status) || ' / ' || MAX(rma_number) || ' / ' || MAX(shop_domain),
           CASE WHEN COUNT(*) = 1
                 AND MAX(nvar_load_status) = 'Ready to Sync'
                 AND MAX(tgt_system_id)    = 'monkey-sports-sbx.ADW'
                 AND MAX(rma_number)       = '77KWNE5'
                 AND MAX(store_name)       = 'hockey-monkey-us-staging'
                 AND MAX(shop_domain)      = 'hockey-monkey-us-staging.myshopify.com'
                THEN 'PASS' ELSE 'FAIL' END
    FROM   hdr
    UNION ALL
    SELECT 3, 'H3  call_reference_id = UUIDv5 of 5318183-sb1.NS / 29804 (not 29804)',
           NVL(MAX(call_reference_id), '(null)'),
           CASE WHEN COUNT(*) = 1
                 AND MAX(call_reference_id) = MAX(receipt_uuid)
                 AND REGEXP_LIKE(MAX(call_reference_id),
                                 '^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$', 'c')
                THEN 'PASS' ELSE 'FAIL' END
    FROM   hdr
    UNION ALL
    SELECT 4, 'L1  exactly 1 line to send: the line above, MS2382461 x 1, rejected or approved',
           COUNT(*) || ' line(s): ' || MAX(item_sku) || ' x ' || MAX(quantity) || ' ' || MAX(status),
           CASE WHEN COUNT(*) = 1
                 AND MAX(external_id) = '5318183-sb1.NS.ItemReceiptLine_29804_1_monkey-sports-sbx.ADW'
                 AND MAX(line_source) = 'RECEIVED'
                 AND MAX(item_sku)    = 'MS2382461'
                 AND MAX(quantity)    = 1
                 AND MAX(status) IN ('rejected', 'approved')
                THEN 'PASS' ELSE 'FAIL' END
    FROM   lin
    UNION ALL
    SELECT 5, 'E1  no other prep header for monkey-sports-sbx.ADW is Ready to Sync, Retry or Processing',
           COUNT(*) || ' other(s)',
           CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
    FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT p
    WHERE  p.tgt_system_id = 'monkey-sports-sbx.ADW'
    AND    p.nvar_load_status IN ('Ready to Sync', 'Retry', 'Processing')
    AND    p.id NOT IN (SELECT h.id FROM hdr h)
)
SELECT check_name, actual, result
FROM  (SELECT seq, check_name, actual, result FROM checks
       UNION ALL
       SELECT 9, 'VERDICT', SUM(DECODE(result, 'PASS', 1, 0)) || ' of ' || COUNT(*) || ' checks passed',
              CASE WHEN SUM(DECODE(result, 'PASS', 0, 1)) = 0 THEN 'READY: start the send'
                   ELSE 'STOP: do not start the send' END
       FROM   checks)
ORDER  BY seq;


/* ---------------------------------------------------------------------
   3. After the test: look at the result, keep it for the team, then restore
   --------------------------------------------------------------------- */
-- SELECT id, nvar_load_status, call_reference_id, nvar_response_id, nvar_sync_datetime, retry_count, next_retry_date,
--        DBMS_LOB.SUBSTR(nvar_load_error_msg, 300, 1) AS error_msg, nvar_load_worker_id, nvar_load_process_id
-- FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
-- WHERE  external_id = '5318183-sb1.NS.ItemReceipt_29804_monkey-sports-sbx.ADW';

-- Restore to the pre-test values (only once the result has been reviewed). One transaction, like
-- section 1: it finds the header and its line by EXTERNAL_ID (the line ID changes on a re-prep),
-- refuses while the row is Processing (the send is still running), and on any problem raises
-- ORA-20000 "STOP: ..." and changes nothing.
-- call_reference_id after the restore: the receipt's UUIDv5 (ba67d5fc-ea1a-559e-8442-5dedfcc44b15),
-- set again with the prep function. Since D-UUID that is the value the prep gives IR0000107 on
-- every run, so the restored row matches what the next prep writes. Never put back 29804: that
-- was the IR internal ID used before D-UUID, and it is not a UUID. If Narvar accepted the test
-- call, this UUID is used up: Narvar ignores a later call that repeats it.
-- SET SERVEROUTPUT ON
-- DECLARE
--     c_header_ext CONSTANT VARCHAR2(100) := '5318183-sb1.NS.ItemReceipt_29804_monkey-sports-sbx.ADW';
--     c_line_ext   CONSTANT VARCHAR2(100) := '5318183-sb1.NS.ItemReceiptLine_29804_1_monkey-sports-sbx.ADW';
--     v_header_id  NUMBER;
--     v_count      NUMBER;
-- BEGIN
--     SELECT COUNT(*), MAX(id)
--     INTO   v_count, v_header_id
--     FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
--     WHERE  tranid = 'IR0000107'
--     OR     external_id = c_header_ext;
--     IF v_count <> 1 THEN
--         RAISE_APPLICATION_ERROR(-20000, 'STOP: ' || v_count
--             || ' prep headers for IR0000107 (expect 1). Nothing changed.');
--     END IF;
--     UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
--     SET    rma_number = NULL, store_name = NULL, shop_domain = NULL,
--            call_reference_id = NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.call_reference_uuid(src_system_id, item_receipt_id),
--            nvar_load_status = 'Hold',
--            nvar_load_error_msg = 'Narvar RMA number missing; Narvar store missing; Line status (disposition) or SKU missing',
--            retry_count = 0, next_retry_date = NULL, nvar_load_worker_id = NULL, nvar_load_process_id = NULL,
--            nvar_load_driver_id = NULL, nvar_response_id = NULL, nvar_response = NULL, nvar_sync_datetime = NULL,
--            ns90_load_flag = 'N', comments = NULL, last_update_date = SYS_EXTRACT_UTC(SYSTIMESTAMP)
--     WHERE  id = v_header_id
--     AND    external_id = c_header_ext
--     AND    NVL(nvar_load_status, 'x') <> 'Processing';
--     IF SQL%ROWCOUNT <> 1 THEN
--         RAISE_APPLICATION_ERROR(-20000, 'STOP: prep header ' || v_header_id || ' not restored: it is not '
--             || c_header_ext || ', or it is still Processing. Nothing changed.');
--     END IF;
--     UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
--     SET    item_sku = 'MS1499201', status = NULL, last_update_date = SYS_EXTRACT_UTC(SYSTIMESTAMP)
--     WHERE  header_id = v_header_id
--     AND    external_id = c_line_ext
--     AND    line_source = 'RECEIVED';
--     IF SQL%ROWCOUNT <> 1 THEN
--         RAISE_APPLICATION_ERROR(-20000, 'STOP: line ' || c_line_ext || ' not found on prep header '
--             || v_header_id || '. Nothing changed.');
--     END IF;
--     COMMIT;
--     DBMS_OUTPUT.PUT_LINE('Restored prep header ' || v_header_id || ' (IR0000107) and line ' || c_line_ext || '.');
-- EXCEPTION
--     WHEN OTHERS THEN
--         ROLLBACK;
--         RAISE;
-- END;
-- /
