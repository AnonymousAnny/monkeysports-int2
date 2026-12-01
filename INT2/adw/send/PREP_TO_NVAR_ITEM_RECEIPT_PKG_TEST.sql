/* =====================================================================
   INT2 - PREP_TO_NVAR_ITEM_RECEIPT_PKG manual test on the real prep rows
   SQL Developer: View > DBMS Output, then Run Script (F5).

   Target system ID used by landing / prep: monkey-sports-sbx.ADW
   All package times are UTC (NVAR_SYNC_DATETIME, NEXT_RETRY_DATE, ...).

   For a full check of the package logic without touching real rows, run
   PREP_TO_NVAR_ITEM_RECEIPT_PKG_SELFTEST.sql instead.
   ===================================================================== */


/* ---------------------------------------------------------------------
   0. What is waiting to be sent (Hold rows are never sent)
   --------------------------------------------------------------------- */
SELECT nvar_load_status, COUNT(*)
FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
WHERE  tgt_system_id = 'monkey-sports-sbx.ADW'
GROUP  BY nvar_load_status;


/* ---------------------------------------------------------------------
   1. Narvar payload preview - one JSON per Ready to Sync header.
      Preview only - check it, never send it by hand (Postman or
      narvar_poc.ps1), not even with a fresh call_reference_id.
      It carries the permanent call_reference_id of the receipt
      (decision D-UUID: one UUIDv5 per Item Receipt, the same on every
      retry and re-prep) and the RMA of a real Narvar return. After
      E2E_TEST_SETUP_77KWNE5.sql the only row is IR0000107 for 77KWNE5,
      which is reserved for the worker send. A hand call would apply
      its status first (approved releases the staging refund), and the
      worker send would then be an untested second approval of the
      same return. Hand tests use the POC bodies in narvar-poc\poc-bodies.
   --------------------------------------------------------------------- */
SELECT p.id,
       p.tranid,
       LOWER(TRIM(p.store_name)) || '.NVAR'  AS connection_system_id,
       p.shop_domain                          AS x_narvar_shop_domain,
       JSON_OBJECT(
           'rma_number'        VALUE p.rma_number,
           'call_reference_id' VALUE p.call_reference_id,
           'items'             VALUE (
               SELECT JSON_ARRAYAGG(
                          JSON_OBJECT(
                              'item_sku' VALUE l.item_sku,
                              'item_id'  VALUE l.narvar_item_id,
                              'quantity' VALUE l.quantity,
                              'status'   VALUE l.status
                              ABSENT ON NULL)
                          ORDER BY DECODE(l.line_source, 'RECEIVED', 1, 2), l.id
                          RETURNING CLOB)
               FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE l
               WHERE  l.header_id = p.id
               AND    NVL(l.quantity, 0) > 0)
           FORMAT JSON
           RETURNING CLOB)                   AS narvar_payload
FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT p
WHERE  p.tgt_system_id    = 'monkey-sports-sbx.ADW'
AND    p.nvar_load_status = 'Ready to Sync'
ORDER  BY p.id;


/* ---------------------------------------------------------------------
   2. Simulate one orchestrator + worker run on the real rows
      - counts eligible records, assigns them to 2 workers
      - reads worker 1, page 1 (batch size 10)
      - saves one result per record, as the worker does:
        first record Success, second Retry
   Rows really change status; section 4 puts them back.
   Never run it (F5 runs it too) between E2E_TEST_SETUP_77KWNE5.sql and
   the E2E send: it would claim the IR0000107 row and mark it Success
   without calling Narvar.
   --------------------------------------------------------------------- */
SET SERVEROUTPUT ON
DECLARE
    v_count    NUMBER;
    v_workers  NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.WORKER_ID_ARRAY;
    v_irs      NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ITEM_RECEIPT_TABLE_TYPE;
    v_upd      NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE;
    v_status   VARCHAR2(10);
    v_err      VARCHAR2(4000);
BEGIN
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.GET_ELIGIBLE_COUNT('monkey-sports-sbx.ADW', v_count);
    DBMS_OUTPUT.PUT_LINE('Eligible           : ' || v_count);
    IF v_count = 0 THEN
        DBMS_OUTPUT.PUT_LINE('Nothing to send - check section 0 (Hold rows are never sent).');
        RETURN;
    END IF;

    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ASSIGN_BATCHES(
        NUM_PROCESSES    => 2,
        WORKER_ID_PREFIX => 'MANUAL-TEST',
        TOTAL_RECORDS    => v_count,
        P_TGT_SYSTEM_ID  => 'monkey-sports-sbx.ADW',
        OUT_WORKER_IDS   => v_workers);
    DBMS_OUTPUT.PUT_LINE('Workers assigned   : ' || v_workers.COUNT);
    IF v_workers.COUNT = 0 THEN
        RETURN;
    END IF;
    DBMS_OUTPUT.PUT_LINE('Worker 1           : ' || v_workers(1));

    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.RETURN_NVAR_ITEM_RECEIPT_DATA(
        P_WORKERID          => v_workers(1),
        P_NVAR_BATCHSIZE    => 10,
        P_POSITION          => 0,
        P_LOAD_PROCESS_ID   => 'MANUAL-TEST-LOAD',
        P_DRIVER_PROCESS_ID => 'MANUAL-TEST-DRIVER',
        O_ITEM_RECEIPTS     => v_irs,
        O_STATUS            => v_status,
        O_ERROR_MSG         => v_err);
    DBMS_OUTPUT.PUT_LINE('Read status        : ' || v_status || ' ' || v_err);
    DBMS_OUTPUT.PUT_LINE('Records in page 1  : ' || v_irs.COUNT);

    FOR i IN 1 .. v_irs.COUNT LOOP
        DBMS_OUTPUT.PUT_LINE('  ' || v_irs(i).tranid
            || ' | rma ' || v_irs(i).rma_number
            || ' | ' || v_irs(i).system_id
            || ' | ' || v_irs(i).shop_domain
            || ' | items ' || v_irs(i).items.COUNT);
        FOR j IN 1 .. v_irs(i).items.COUNT LOOP
            DBMS_OUTPUT.PUT_LINE('      ' || v_irs(i).items(j).item_sku
                || ' x' || v_irs(i).items(j).quantity
                || ' ' || v_irs(i).items(j).status);
        END LOOP;
    END LOOP;

    /* one-entry status call per record, as the worker does after each POST */
    IF v_irs.COUNT >= 1 THEN
        v_upd := NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE();
        v_upd.EXTEND;
        v_upd(1).worker_id        := v_workers(1);
        v_upd(1).status_value     := 'Success';
        v_upd(1).process_id       := 'MANUAL-TEST-LOAD';
        v_upd(1).nvar_external_id := v_irs(1).external_id;
        v_upd(1).response_id      := 'TEST-RESPONSE-1';
        v_upd(1).response         := '{"status":"test"}';
        NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS(v_upd);
    END IF;
    IF v_irs.COUNT >= 2 THEN
        v_upd := NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE();
        v_upd.EXTEND;
        v_upd(1).worker_id        := v_workers(1);
        v_upd(1).status_value     := 'Retry';
        v_upd(1).error_msg        := 'HTTP 429 (manual test)';
        v_upd(1).process_id       := 'MANUAL-TEST-LOAD';
        v_upd(1).nvar_external_id := v_irs(2).external_id;
        NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS(v_upd);
        NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS(v_upd);  -- replay: must not count twice
    END IF;
    DBMS_OUTPUT.PUT_LINE('Results saved      : ' || LEAST(v_irs.COUNT, 2));
END;
/


/* ---------------------------------------------------------------------
   3. Verify
      Expect: first record Success (response TEST-RESPONSE-1),
              second Retry with RETRY_COUNT 1 (not 2: the replay is ignored)
              and NEXT_RETRY_DATE about 15 min after now (UTC),
              the rest Processing with a MANUAL-TEST-<guid>_n worker ID.
   --------------------------------------------------------------------- */
SELECT id, tranid, nvar_load_status, nvar_load_worker_id, nvar_load_process_id,
       nvar_response_id, nvar_sync_datetime, retry_count, next_retry_date,
       SYS_EXTRACT_UTC(SYSTIMESTAMP) AS utc_now,
       DBMS_LOB.SUBSTR(nvar_load_error_msg, 200, 1) AS error_msg
FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
WHERE  tgt_system_id = 'monkey-sports-sbx.ADW'
ORDER  BY id;


/* ---------------------------------------------------------------------
   4. Reset the test (put the touched rows back to Ready to Sync)
   --------------------------------------------------------------------- */
-- UPDATE NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
-- SET    nvar_load_status = 'Ready to Sync', nvar_load_worker_id = NULL,
--        nvar_load_process_id = NULL, nvar_load_driver_id = NULL,
--        nvar_response_id = NULL, nvar_response = NULL, nvar_sync_datetime = NULL,
--        nvar_load_error_msg = NULL, retry_count = 0, next_retry_date = NULL,
--        ns90_load_flag = 'N'
-- WHERE  nvar_load_worker_id LIKE 'MANUAL-TEST-%';
-- COMMIT;
