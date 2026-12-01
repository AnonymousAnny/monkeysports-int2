/* =====================================================================
   INT2 - PREP_TO_NVAR_ITEM_RECEIPT_PKG self-test (no OIC, no Narvar)

   Creates 6 throw-away prep headers under a unique test target
   (SELFTEST-<random>.ADW), runs the orchestrator / worker call sequence
   with PASS/FAIL checks, then deletes every test row - also when a check
   or the block itself fails. Real rows (monkey-sports-sbx.ADW) are never
   touched: every procedure filters by target, worker ID or external ID.

   SQL Developer: View > DBMS Output, then Run Script (F5).
   ===================================================================== */
SET SERVEROUTPUT ON SIZE UNLIMITED
DECLARE
    v_tgt     VARCHAR2(100) := 'SELFTEST-' || SUBSTR(RAWTOHEX(SYS_GUID()), 1, 12) || '.ADW';
    v_tag     VARCHAR2(30)  := SUBSTR(RAWTOHEX(SYS_GUID()), 1, 10);
    v_orig_tz VARCHAR2(100) := SESSIONTIMEZONE;
    n_pass    PLS_INTEGER := 0;
    n_fail    PLS_INTEGER := 0;

    TYPE num_tab IS TABLE OF NUMBER INDEX BY PLS_INTEGER;
    h         num_tab;
    v_cnt     NUMBER;
    v_w       NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.WORKER_ID_ARRAY;
    v_w3      NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.WORKER_ID_ARRAY;
    v_w4      NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.WORKER_ID_ARRAY;
    v_irs     NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ITEM_RECEIPT_TABLE_TYPE;
    v_upd     NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE;
    v_status  VARCHAR2(10);
    v_err     VARCHAR2(4000);
    v_wa      VARCHAR2(4000);
    v_wb      VARCHAR2(4000);
    v_st      VARCHAR2(50);
    v_rc      NUMBER;
    v_nrd     TIMESTAMP;
    v_sync    TIMESTAMP;
    v_sync1   TIMESTAMP;
    v_resp    VARCHAR2(4000);
    v_msg     VARCHAR2(4000);
    v_cmt     VARCHAR2(4000);
    v_proc    VARCHAR2(4000);
    v_ext     VARCHAR2(100);     -- local functions cannot be called inside SQL

    PROCEDURE ok (p_cond IN BOOLEAN, p_name IN VARCHAR2) IS
    BEGIN
        IF NVL(p_cond, FALSE) THEN
            n_pass := n_pass + 1;
            DBMS_OUTPUT.PUT_LINE('PASS  ' || p_name);
        ELSE
            n_fail := n_fail + 1;
            DBMS_OUTPUT.PUT_LINE('FAIL  ' || p_name);
        END IF;
    END ok;

    FUNCTION utc_now RETURN TIMESTAMP IS
    BEGIN
        RETURN SYS_EXTRACT_UTC(SYSTIMESTAMP);
    END utc_now;

    FUNCTION ext (p_n IN PLS_INTEGER) RETURN VARCHAR2 IS
    BEGIN
        RETURN 'ST-' || v_tag || '-' || p_n;
    END ext;

    PROCEDURE get_row (p_id IN NUMBER) IS
    BEGIN
        SELECT nvar_load_status, NVL(retry_count, 0), next_retry_date, nvar_sync_datetime,
               nvar_response_id, DBMS_LOB.SUBSTR(nvar_load_error_msg, 300, 1), comments, nvar_load_process_id
        INTO   v_st, v_rc, v_nrd, v_sync, v_resp, v_msg, v_cmt, v_proc
        FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
        WHERE  id = p_id;
    END get_row;

    FUNCTION worker_of (p_id IN NUMBER) RETURN VARCHAR2 IS
        v VARCHAR2(4000);
    BEGIN
        SELECT nvar_load_worker_id INTO v FROM NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT WHERE id = p_id;
        RETURN v;
    END worker_of;

    FUNCTION entry (p_worker IN VARCHAR2, p_status IN VARCHAR2, p_ext IN VARCHAR2,
                    p_err IN VARCHAR2 DEFAULT NULL, p_resp_id IN VARCHAR2 DEFAULT NULL)
        RETURN NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TYPE IS
        e NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TYPE;
    BEGIN
        e.worker_id        := p_worker;
        e.status_value     := p_status;
        e.nvar_external_id := p_ext;
        e.error_msg        := p_err;
        e.process_id       := 'SELFTEST-LOAD';
        e.response_id      := p_resp_id;
        IF p_resp_id IS NOT NULL THEN
            e.response := '{"id":"' || p_resp_id || '"}';
        END IF;
        RETURN e;
    END entry;

    PROCEDURE upd1 (p_e IN NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TYPE) IS
        t NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE :=
          NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE();
    BEGIN
        t.EXTEND;
        t(1) := p_e;
        NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS(t);
    END upd1;

    FUNCTION eligible RETURN NUMBER IS
        c NUMBER;
    BEGIN
        NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.GET_ELIGIBLE_COUNT(v_tgt, c);
        RETURN c;
    END eligible;

    PROCEDURE set_tz (p_tz IN VARCHAR2) IS
    BEGIN
        EXECUTE IMMEDIATE 'ALTER SESSION SET TIME_ZONE = ''' || p_tz || '''';
    END set_tz;

    /* Serial deletes, committed one by one: on ADW's MEDIUM/HIGH services
       parallel DML is on, and deleting the headers in the same transaction
       as a parallel delete of their lines deadlocks (ORA-12860). */
    PROCEDURE cleanup IS
    BEGIN
        ROLLBACK;
        DELETE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ FROM NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
        WHERE  header_id IN (SELECT id FROM NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT WHERE tgt_system_id = v_tgt);
        COMMIT;
        DELETE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ FROM NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
        WHERE  tgt_system_id = v_tgt;
        COMMIT;
        set_tz(v_orig_tz);
    END cleanup;
BEGIN
    DBMS_OUTPUT.PUT_LINE('Self-test target ' || v_tgt || ', session time zone ' || v_orig_tz);

    /* ---------- setup: 6 headers, 1 line each; H1 also gets a NOT_RECEIVED
                  line and a quantity-0 line (must not be returned) ---------- */
    FOR n IN 1 .. 6 LOOP
        v_ext := ext(n);
        INSERT INTO NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
               (external_id, call_reference_id, rma_number, store_name, shop_domain,
                item_receipt_id, tranid, nvar_load_status, retry_count,
                src_system_id, tgt_system_id, prep_process_id, last_update_date)
        VALUES (v_ext, TO_CHAR(990000 + n), 'RMA-ST-' || n, ' SelfTest-Store ', 'selftest-store.myshopify.com',
                990000 + n, 'IR-ST-' || n, 'Ready to Sync', 0,
                'SELFTEST.NS', v_tgt, 'SELFTEST', SYS_EXTRACT_UTC(SYSTIMESTAMP))
        RETURNING id INTO h(n);

        INSERT INTO NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
               (header_id, external_id, line_source, item_sku, quantity, status, tgt_system_id)
        VALUES (h(n), v_ext || '-L1', 'RECEIVED', 'SKU-' || n, 1, 'approved', v_tgt);
    END LOOP;
    v_ext := ext(1);
    INSERT INTO NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
           (header_id, external_id, line_source, item_sku, quantity, status, tgt_system_id)
    VALUES (h(1), v_ext || '-NR', 'NOT_RECEIVED', 'SKU-1', 1, 'not_received', v_tgt);
    INSERT INTO NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
           (header_id, external_id, line_source, item_sku, quantity, status, tgt_system_id)
    VALUES (h(1), v_ext || '-Q0', 'RECEIVED', 'SKU-1', 0, 'approved', v_tgt);
    COMMIT;

    /* ---------- T1-T4: counting and assignment ---------- */
    ok(eligible = 6, 'T1  GET_ELIGIBLE_COUNT sees the 6 Ready to Sync rows');

    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ASSIGN_BATCHES(2, 'SELFTEST', 0, v_tgt, v_w);
    ok(v_w.COUNT = 0 AND eligible = 6, 'T2  TOTAL_RECORDS 0 assigns nothing');

    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ASSIGN_BATCHES(2, 'SELFTEST', 4, v_tgt, v_w3);
    SELECT COUNT(*) INTO v_cnt FROM NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
    WHERE  tgt_system_id = v_tgt AND nvar_load_status = 'Processing';
    ok(v_w3.COUNT = 2 AND v_cnt = 4, 'T3a 4 rows claimed by 2 workers');
    v_wa := worker_of(h(1));
    v_wb := worker_of(h(2));
    ok(v_wa = worker_of(h(3)) AND v_wb = worker_of(h(4)) AND v_wa <> v_wb, 'T3b round-robin H1,H3 / H2,H4');
    ok(v_wa LIKE 'SELFTEST-%' AND (v_wa LIKE '%\_1' ESCAPE '\' OR v_wa LIKE '%\_2' ESCAPE '\'), 'T3c worker ID format <prefix>-<guid>_<n>');

    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ASSIGN_BATCHES(2, 'SELFTEST', 1, v_tgt, v_w4);
    ok(v_w4.COUNT = 1 AND worker_of(h(5)) = v_w4(1) AND v_w4(1) NOT IN (v_w3(1), v_w3(2)),
       'T4a same prefix again gets its own worker ID and only its own worker');
    ok(eligible = 1, 'T4b just-claimed rows are not stale in this session (time zone independent)');

    /* ---------- T5: worker A reads its pages ---------- */
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.RETURN_NVAR_ITEM_RECEIPT_DATA(
        v_wa, 10, 0, 'LOAD-A', 'DRIVER-A', v_irs, v_status, v_err);
    ok(v_status = 'S' AND v_irs.COUNT = 2 AND v_irs(1).id = h(1) AND v_irs(2).id = h(3), 'T5a page 1 returns H1, H3');
    ok(v_irs(1).system_id = 'selftest-store.NVAR', 'T5b SYSTEM_ID = lower(trim(store)) || .NVAR');
    ok(v_irs(1).items.COUNT = 2 AND v_irs(1).items(1).line_source = 'RECEIVED'
       AND v_irs(1).items(2).line_source = 'NOT_RECEIVED', 'T5c items: RECEIVED first, NOT_RECEIVED next, qty 0 left out');
    get_row(h(1));
    ok(v_proc = 'LOAD-A', 'T5d load process ID stamped');
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.RETURN_NVAR_ITEM_RECEIPT_DATA(
        v_wa, 10, 10, 'LOAD-A', 'DRIVER-A', v_irs, v_status, v_err);
    ok(v_status = 'S' AND v_irs.COUNT = 0, 'T5e next page empty = end of data');

    /* ---------- T6-T7: per-record results, and replaying them ---------- */
    upd1(entry(v_wa, 'Success', ext(1), NULL, 'RESP-1'));
    upd1(entry(v_wa, 'Retry',   ext(3), 'HTTP 429 (self-test)'));
    get_row(h(1));
    v_sync1 := v_sync;
    ok(v_st = 'Success' AND v_resp = 'RESP-1' AND v_sync IS NOT NULL, 'T6a Success saved with response ID and sync time');
    get_row(h(3));
    ok(v_st = 'Retry' AND v_rc = 1
       AND v_nrd BETWEEN utc_now + INTERVAL '14' MINUTE AND utc_now + INTERVAL '16' MINUTE,
       'T6b Retry: 1 attempt, next try in ~15 min (UTC)');

    v_upd := NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE(
                 entry(v_wa, 'Success', ext(1), NULL, 'RESP-1'),
                 entry(v_wa, 'Retry',   ext(3), 'HTTP 429 (self-test)'));
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS(v_upd);
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS(v_upd);
    get_row(h(3));
    ok(v_st = 'Retry' AND v_rc = 1, 'T7a replayed Retry entries are not counted again');
    get_row(h(1));
    ok(v_st = 'Success' AND v_sync = v_sync1, 'T7b replayed Success leaves the first sync time');

    /* ---------- T8-T9: worker B, Failed, page-level fault, late Success ---------- */
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.RETURN_NVAR_ITEM_RECEIPT_DATA(
        v_wb, 1, 0, 'LOAD-B', 'DRIVER-B', v_irs, v_status, v_err);
    ok(v_irs.COUNT = 1 AND v_irs(1).id = h(2), 'T8a worker B page 1 (size 1) = H2');
    upd1(entry(v_wb, 'Failed', ext(2), 'HTTP 400 unknown SKU (self-test)'));
    get_row(h(2));
    ok(v_st = 'Failed' AND v_rc = 1 AND v_nrd IS NULL, 'T8b Failed: no retry date');
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.RETURN_NVAR_ITEM_RECEIPT_DATA(
        v_wb, 1, 1, 'LOAD-B', 'DRIVER-B', v_irs, v_status, v_err);
    ok(v_irs.COUNT = 1 AND v_irs(1).id = h(4), 'T8c worker B page 2 = H4 (window not shifted by H2 finishing)');
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS_EXCEPTION(
        v_wb, 'LOAD-B', 'Error', 'page fault (self-test)', 1, 1);
    get_row(h(4));
    ok(v_st = 'Retry' AND v_rc = 1, 'T8d page-level fault: unsent H4 -> Retry');
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS_EXCEPTION(
        v_wb, 'LOAD-B', 'Error', 'page fault (self-test)', 1, 0);
    get_row(h(2));
    ok(v_st = 'Failed' AND v_rc = 1, 'T8e page-level fault leaves an already finished row alone');
    upd1(entry(v_wb, 'Success', ext(4), NULL, 'RESP-4'));
    get_row(h(4));
    ok(v_st = 'Success' AND v_resp = 'RESP-4', 'T9  late Success on a Retry row is recorded');

    /* ---------- T10: bad entries are reported, good ones in the same call kept ---------- */
    v_upd := NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.BATCH_UPDATE_TABLE(
                 entry(NULL,    'Retry',   ext(5), 'no worker'),
                 entry(v_wa,    'Success', 'NO-SUCH-' || v_tag),
                 entry(v_w4(1), 'Bogus',   ext(5)),
                 entry(v_w4(1), ' success ', ext(5), NULL, 'RESP-5'));
    BEGIN
        NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.UPDATE_BATCH_STATUS(v_upd);
        ok(FALSE, 'T10a problems raise ORA-20001');
    EXCEPTION
        WHEN OTHERS THEN
            v_err := SQLERRM;
            ok(SQLCODE = -20001 AND INSTR(v_err, 'WORKER_ID missing') > 0 AND INSTR(v_err, 'no prep row') > 0
               AND INSTR(v_err, 'unknown STATUS_VALUE') > 0, 'T10a problems raise ORA-20001 naming each one');
    END;
    get_row(h(5));
    ok(v_st = 'Success' AND v_resp = 'RESP-5', 'T10b valid entry in the same call saved (" success " normalised)');

    /* ---------- T11: a stopped worker's row counts one attempt ---------- */
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ASSIGN_BATCHES(1, 'SELFTEST', 1, v_tgt, v_w);
    ok(v_w.COUNT = 1 AND worker_of(h(6)) = v_w(1), 'T11a H6 claimed');
    UPDATE NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT SET last_update_date = SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '3' HOUR WHERE id = h(6);
    COMMIT;
    ok(eligible = 1, 'T11b stale Processing row is counted, so the orchestrator still runs');
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ASSIGN_BATCHES(1, 'SELFTEST', 5, v_tgt, v_w);
    get_row(h(6));
    ok(v_st = 'Retry' AND v_rc = 1 AND v_msg LIKE 'No result from worker%' AND v_w.COUNT = 0,
       'T11c stale row -> Retry with one attempt, not handed straight to another worker');

    /* ---------- T12: Retry due-ness does not depend on the session time zone ---------- */
    UPDATE NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT SET next_retry_date = SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '1' MINUTE WHERE id = h(3);
    COMMIT;
    set_tz('-08:00');        v_cnt := eligible;
    set_tz('Asia/Calcutta'); ok(v_cnt = 1 AND eligible = 1, 'T12a due Retry counted in -08:00 and in Asia/Calcutta');
    UPDATE NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT SET next_retry_date = SYS_EXTRACT_UTC(SYSTIMESTAMP) + INTERVAL '10' MINUTE WHERE id = h(3);
    COMMIT;
    set_tz('-08:00');        v_cnt := eligible;
    set_tz('Asia/Calcutta'); ok(v_cnt = 0 AND eligible = 0, 'T12b not-yet-due Retry not counted in either zone');
    set_tz(v_orig_tz);

    /* ---------- T13: a due Retry is claimed again; old worker's late error ignored ---------- */
    UPDATE NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT SET next_retry_date = SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '1' MINUTE WHERE id = h(3);
    COMMIT;
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.ASSIGN_BATCHES(1, 'SELFTEST', 5, v_tgt, v_w);
    ok(v_w.COUNT = 1 AND worker_of(h(3)) = v_w(1) AND v_w(1) <> v_wa, 'T13a due Retry re-claimed by a new worker');
    NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG.RETURN_NVAR_ITEM_RECEIPT_DATA(
        v_w(1), 10, 0, 'LOAD-C', 'DRIVER-C', v_irs, v_status, v_err);
    ok(v_irs.COUNT = 1 AND v_irs(1).id = h(3) AND v_irs(1).retry_count = 1, 'T13b new worker gets H3 with RETRY_COUNT 1');
    upd1(entry(v_wa, 'Retry', ext(3), 'late error from the first worker (self-test)'));
    get_row(h(3));
    ok(v_st = 'Processing' AND v_rc = 1, 'T13c late error from the previous worker is ignored');
    upd1(entry(v_w(1), 'Success', ext(3), NULL, 'RESP-3'));
    get_row(h(3));
    ok(v_st = 'Success', 'T13d new worker''s Success saved');

    /* ---------- T14: Success arriving after the row was re-prepared ---------- */
    UPDATE NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT SET nvar_load_status = 'Ready to Sync' WHERE id = h(2);
    COMMIT;
    upd1(entry(v_wb, 'Success', ext(2), NULL, 'RESP-2-LATE'));
    get_row(h(2));
    ok(v_st = 'Ready to Sync' AND v_cmt LIKE 'Earlier send accepted by Narvar%', 'T14 re-prepared row keeps Ready to Sync, trace in COMMENTS');

    /* ---------- cleanup ---------- */
    cleanup;
    SELECT COUNT(*) INTO v_cnt FROM NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT WHERE tgt_system_id = v_tgt;
    ok(v_cnt = 0, 'CLEANUP all test rows removed');

    DBMS_OUTPUT.PUT_LINE('------------------------------------------------------------');
    DBMS_OUTPUT.PUT_LINE('RESULT: ' || n_pass || ' passed, ' || n_fail || ' failed');
EXCEPTION
    WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('ERROR  ' || SQLERRM);
        DBMS_OUTPUT.PUT_LINE(DBMS_UTILITY.FORMAT_ERROR_BACKTRACE);
        cleanup;
        DBMS_OUTPUT.PUT_LINE('Test rows removed. RESULT so far: ' || n_pass || ' passed, ' || n_fail || ' failed');
END;
/
