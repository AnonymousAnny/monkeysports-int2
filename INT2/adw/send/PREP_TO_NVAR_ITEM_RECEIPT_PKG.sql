/* =====================================================================
   MonkeySports - INT2: NetSuite RMA Item Receipt to Narvar Return Approval
   Prep -> Narvar package (INTY.4 / INTY.5)

   Package : NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG  (IDD 2.2.7)
   Pattern : Stussy ADW_Send_for_BKMN_RMA_Orchestrator / _Worker
             (NS90_BKMN_PREPARED.PREP_TO_BKMN_RETURN_PKG)

   Called by
     ADW_Send_for_NVAR_ItemReceipt_Orchestrator
        ASSIGN_BATCHES
     ADW_Send_for_NVAR_ItemReceipt_Worker
        RETURN_NVAR_ITEM_RECEIPT_DATA      once per page
        UPDATE_BATCH_STATUS                once per record (one-entry list)
        UPDATE_BATCH_STATUS_EXCEPTION      page-level fault only
     NS_Prepare_ADW_for_NVAR_ItemReceipt
        GET_ELIGIBLE_COUNT                 totalRecordsToProcess / skip when 0

   Decisions applied
     W-D1 (a) one batch can hold several stores; every record carries
              SYSTEM_ID = STORE_NAME || '.NVAR' and the worker looks up
              ACCESS_TOKEN / ACCOUNT_ID per record
     W-D2     CONNECTION_CONFIG_LOOKUP key SYSTEM_ID (INT1 convention)
     W-D4     status update carries RESPONSE_ID and RESPONSE
     W-D5     success code is decided by the worker (POC); this package
              receives Success / Retry / Failed / Error

   Header status (NVAR_LOAD_STATUS)
     Ready to Sync -> Processing        ASSIGN_BATCHES (new worker ID per call)
     Processing    -> Success           Narvar accepted the call
                   -> Retry             429 / 5xx / timeout, or the worker stopped
                                        reporting for c_stale_minutes; back-off
                                        15 / 30 / 60 / 120 min
                   -> Failed            4xx, or the c_max_retry-th attempt
     Retry (due)   -> Processing        ASSIGN_BATCHES
     Hold is set by the prep package and is never picked up here.

   Rules that keep Narvar from getting the same receipt twice
     - an error result counts only while the row is Processing for the
       worker that reports it, so replayed or late entries do nothing
     - a Success is recorded whatever the row's state, unless it is
       already Success or was re-prepared with newer data
     - a worker refreshes all its Processing rows on every page read,
       so only a stopped worker's rows go stale
     - a stale row becomes Retry (one attempt counted), never straight
       Processing for another worker
     - worker IDs are unique per ASSIGN_BATCHES call, even when OIC
       passes the same prefix twice

   Times are UTC TIMESTAMPs on both sides of every comparison, so the
   caller's session time zone (SQL Developer: Asia/Calcutta) has no effect.

   Run as ADMIN (or NS90_NVAR_PREPARED) with Run Script (F5).
   ===================================================================== */

CREATE OR REPLACE PACKAGE NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG AS

    TYPE WORKER_ID_ARRAY IS TABLE OF VARCHAR2(4000);

    TYPE ITEM_LINE_TYPE IS RECORD (
        ID                NUMBER,
        HEADER_ID         NUMBER,
        EXTERNAL_ID       VARCHAR2(4000),
        LINE_SOURCE       VARCHAR2(20),
        ITEM_SKU          VARCHAR2(4000),
        NARVAR_ITEM_ID    VARCHAR2(4000),
        QUANTITY          NUMBER,
        STATUS            VARCHAR2(50),
        DISPOSITION       VARCHAR2(4000),
        REJECT_REASON     VARCHAR2(4000)
    );
    TYPE ITEM_LINE_TABLE_TYPE IS TABLE OF ITEM_LINE_TYPE;

    TYPE ITEM_RECEIPT_TYPE IS RECORD (
        ID                NUMBER,
        EXTERNAL_ID       VARCHAR2(4000),
        CALL_REFERENCE_ID VARCHAR2(100),
        RMA_NUMBER        VARCHAR2(4000),
        STORE_NAME        VARCHAR2(4000),
        SHOP_DOMAIN       VARCHAR2(4000),
        SYSTEM_ID         VARCHAR2(4000),
        ITEM_RECEIPT_ID   NUMBER,
        TRANID            VARCHAR2(4000),
        RMA_ID            NUMBER,
        RMA_TRANID        VARCHAR2(4000),
        RETRY_COUNT       NUMBER,
        SRC_SYSTEM_ID     VARCHAR2(4000),
        TGT_SYSTEM_ID     VARCHAR2(4000),
        ITEMS             ITEM_LINE_TABLE_TYPE
    );
    TYPE ITEM_RECEIPT_TABLE_TYPE IS TABLE OF ITEM_RECEIPT_TYPE;

    TYPE BATCH_UPDATE_TYPE IS RECORD (
        WORKER_ID         VARCHAR2(4000),
        STATUS_VALUE      VARCHAR2(4000),
        ERROR_MSG         CLOB,
        PROCESS_ID        VARCHAR2(4000),
        NVAR_EXTERNAL_ID  VARCHAR2(4000),
        RESPONSE_ID       VARCHAR2(4000),
        RESPONSE          CLOB
    );
    TYPE BATCH_UPDATE_TABLE IS TABLE OF BATCH_UPDATE_TYPE;

    /* Claims up to TOTAL_RECORDS (must be > 0) eligible headers for one target
       and spreads them over NUM_PROCESSES workers. Worker IDs are
       <WORKER_ID_PREFIX>-<guid>_<n>, unique per call. Returns only the workers
       that received records; an empty array means nothing to send. */
    PROCEDURE ASSIGN_BATCHES (
        NUM_PROCESSES     IN  NUMBER,
        WORKER_ID_PREFIX  IN  VARCHAR2,
        TOTAL_RECORDS     IN  NUMBER,
        P_TGT_SYSTEM_ID   IN  VARCHAR2,
        OUT_WORKER_IDS    OUT WORKER_ID_ARRAY
    );

    /* One page of the worker's records (OFFSET P_POSITION, size P_NVAR_BATCHSIZE)
       with their items. Empty list = end of data. O_STATUS 'E' = database error:
       the list is empty and the worker must fail, not treat it as end of data. */
    PROCEDURE RETURN_NVAR_ITEM_RECEIPT_DATA (
        P_WORKERID          IN  VARCHAR2,
        P_NVAR_BATCHSIZE    IN  NUMBER,
        P_POSITION          IN  NUMBER,
        P_LOAD_PROCESS_ID   IN  VARCHAR2,
        P_DRIVER_PROCESS_ID IN  VARCHAR2,
        O_ITEM_RECEIPTS     OUT ITEM_RECEIPT_TABLE_TYPE,
        O_STATUS            OUT VARCHAR2,
        O_ERROR_MSG         OUT VARCHAR2
    );

    /* STATUS_VALUE: Success | Retry | Error (= Retry) | Failed (no retry).
       Safe to call again with the same entries. Valid entries are saved even
       when others are not; then it raises ORA-20001 listing the problems
       (unknown external ID, unknown status, missing worker ID). */
    PROCEDURE UPDATE_BATCH_STATUS (
        INPUT_BATCHES     IN  BATCH_UPDATE_TABLE
    );

    /* Page-level fault: every record of the page window that is still
       Processing for this worker gets one attempt counted (Retry, or Failed
       when STATUS_VALUE = 'Failed' or the attempt limit is reached). */
    PROCEDURE UPDATE_BATCH_STATUS_EXCEPTION (
        P_WORKER_ID       IN  VARCHAR2,
        PROCESS_ID        IN  VARCHAR2,
        STATUS_VALUE      IN  VARCHAR2,
        ERROR             IN  CLOB,
        P_WORKER_SIZE     IN  NUMBER,
        P_POSITION        IN  NUMBER
    );

    /* Ready to Sync + due Retry + stale Processing (ASSIGN_BATCHES turns the
       stale ones into Retry, so the orchestrator must still be called). */
    PROCEDURE GET_ELIGIBLE_COUNT (
        P_TGT_SYSTEM_ID   IN  VARCHAR2,
        O_COUNT           OUT NUMBER
    );

END PREP_TO_NVAR_ITEM_RECEIPT_PKG;
/


CREATE OR REPLACE PACKAGE BODY NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG AS

    c_max_retry      CONSTANT PLS_INTEGER := 5;     -- Q30: same as the prep package
    c_retry_minutes  CONSTANT PLS_INTEGER := 15;    -- first retry wait; doubles each attempt
    c_stale_minutes  CONSTANT PLS_INTEGER := 120;   -- no page read for this long = worker stopped


    /* -----------------------------------------------------------------
       One failed attempt for one header that is still Processing.
       p_status_value 'Failed' = no retry; anything else = Retry with
       back-off, Failed once c_max_retry attempts are used.
       ----------------------------------------------------------------- */
    PROCEDURE mark_error (
        p_id           IN NUMBER,
        p_status_value IN VARCHAR2,
        p_error        IN CLOB,
        p_process_id   IN VARCHAR2,
        p_now          IN TIMESTAMP
    ) IS
    BEGIN
        UPDATE ns90_nvar_prepared.nvar_prep_item_receipt p
        SET    p.retry_count          = NVL(p.retry_count, 0) + 1,
               p.nvar_load_status     = CASE
                                            WHEN p_status_value = 'Failed'                THEN 'Failed'
                                            WHEN NVL(p.retry_count, 0) + 1 >= c_max_retry THEN 'Failed'
                                            ELSE 'Retry'
                                        END,
               p.next_retry_date      = CASE
                                            WHEN p_status_value = 'Failed'                THEN NULL
                                            WHEN NVL(p.retry_count, 0) + 1 >= c_max_retry THEN NULL
                                            ELSE p_now + NUMTODSINTERVAL(
                                                     c_retry_minutes * POWER(2, NVL(p.retry_count, 0)), 'MINUTE')
                                        END,
               p.nvar_load_error_msg  = p_error,
               p.nvar_load_process_id = NVL(p_process_id, p.nvar_load_process_id),
               p.last_update_date     = p_now
        WHERE  p.id = p_id
        AND    p.nvar_load_status = 'Processing';
    END mark_error;


    /* -----------------------------------------------------------------
       1. ASSIGN_BATCHES  (orchestrator)
       ----------------------------------------------------------------- */
    PROCEDURE ASSIGN_BATCHES (
        NUM_PROCESSES     IN  NUMBER,
        WORKER_ID_PREFIX  IN  VARCHAR2,
        TOTAL_RECORDS     IN  NUMBER,
        P_TGT_SYSTEM_ID   IN  VARCHAR2,
        OUT_WORKER_IDS    OUT WORKER_ID_ARRAY
    ) AS
        v_now     TIMESTAMP(6)   := SYS_EXTRACT_UTC(SYSTIMESTAMP);
        v_stale   TIMESTAMP(6)   := v_now - NUMTODSINTERVAL(c_stale_minutes, 'MINUTE');
        v_workers PLS_INTEGER    := GREATEST(NVL(TRUNC(NUM_PROCESSES), 1), 1);
        v_limit   NUMBER         := TRUNC(TOTAL_RECORDS);
        v_run     VARCHAR2(4000) := NVL(SUBSTR(WORKER_ID_PREFIX, 1, 200), 'NVAR-IR')
                                    || '-' || RAWTOHEX(SYS_GUID());
    BEGIN
        OUT_WORKER_IDS := WORKER_ID_ARRAY();

        /* Rows of a worker that stopped reading pages: count the attempt.
           They come back through Retry with back-off, or end Failed. */
        FOR r IN (SELECT p.id, p.nvar_load_worker_id
                  FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                  WHERE  p.tgt_system_id    = P_TGT_SYSTEM_ID
                  AND    p.nvar_load_status = 'Processing'
                  AND    p.last_update_date < v_stale)
        LOOP
            mark_error(r.id, 'Retry',
                       'No result from worker ' || r.nvar_load_worker_id || ' within '
                       || c_stale_minutes || ' minutes; counted as a failed attempt. '
                       || 'If this repeats, check Narvar before the record is sent again.',
                       NULL, v_now);
        END LOOP;

        IF v_limit IS NULL OR v_limit <= 0 THEN
            COMMIT;
            RETURN;
        END IF;

        /* The WHERE on the update re-checks each row after locking it, so a
           row claimed or finished by another session meanwhile is left alone.
           Serial on purpose: ADW's MEDIUM/HIGH services enable parallel DML,
           and the SELECT below reads this table in the same transaction
           (ORA-12838 after a parallel MERGE). */
        MERGE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ INTO ns90_nvar_prepared.nvar_prep_item_receipt tgt
        USING (
            SELECT id,
                   v_run || '_' || TO_CHAR(MOD(ROWNUM - 1, v_workers) + 1) AS worker_id
            FROM  (SELECT p.id
                   FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                   WHERE  p.tgt_system_id = P_TGT_SYSTEM_ID
                   AND   (   p.nvar_load_status = 'Ready to Sync'
                          OR (p.nvar_load_status = 'Retry'
                              AND (p.next_retry_date IS NULL OR p.next_retry_date <= v_now)))
                   ORDER  BY p.id)
            WHERE  ROWNUM <= v_limit
        ) src
        ON (tgt.id = src.id)
        WHEN MATCHED THEN UPDATE SET
               tgt.nvar_load_status    = 'Processing',
               tgt.nvar_load_worker_id = src.worker_id,
               tgt.last_update_date    = v_now
            WHERE  tgt.nvar_load_status = 'Ready to Sync'
               OR (tgt.nvar_load_status = 'Retry'
                   AND (tgt.next_retry_date IS NULL OR tgt.next_retry_date <= v_now));

        SELECT DISTINCT p.nvar_load_worker_id
        BULK COLLECT INTO OUT_WORKER_IDS
        FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
        WHERE  p.tgt_system_id    = P_TGT_SYSTEM_ID
        AND    p.nvar_load_status = 'Processing'
        AND    SUBSTR(p.nvar_load_worker_id, 1, LENGTH(v_run) + 1) = v_run || '_'
        ORDER  BY 1;

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK;
            RAISE;
    END ASSIGN_BATCHES;


    /* -----------------------------------------------------------------
       2. RETURN_NVAR_ITEM_RECEIPT_DATA  (worker, once per page)
          Pages through the worker's records by ID without filtering on
          status, so records finished by earlier pages do not shift the
          window. Only records still Processing for this worker are
          returned, so nothing is sent twice.
       ----------------------------------------------------------------- */
    PROCEDURE RETURN_NVAR_ITEM_RECEIPT_DATA (
        P_WORKERID          IN  VARCHAR2,
        P_NVAR_BATCHSIZE    IN  NUMBER,
        P_POSITION          IN  NUMBER,
        P_LOAD_PROCESS_ID   IN  VARCHAR2,
        P_DRIVER_PROCESS_ID IN  VARCHAR2,
        O_ITEM_RECEIPTS     OUT ITEM_RECEIPT_TABLE_TYPE,
        O_STATUS            OUT VARCHAR2,
        O_ERROR_MSG         OUT VARCHAR2
    ) AS
        TYPE id_tab IS TABLE OF NUMBER;
        v_ids   id_tab;
        v_hdr   ITEM_RECEIPT_TYPE;
        v_empty ITEM_RECEIPT_TYPE;
        v_now   TIMESTAMP(6) := SYS_EXTRACT_UTC(SYSTIMESTAMP);
    BEGIN
        O_STATUS        := 'S';
        O_ERROR_MSG     := NULL;
        O_ITEM_RECEIPTS := ITEM_RECEIPT_TABLE_TYPE();

        /* Heartbeat: this worker is alive, so none of its rows is stale.
           Serial: the table is read again below in this transaction. */
        UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ ns90_nvar_prepared.nvar_prep_item_receipt p
        SET    p.last_update_date = v_now
        WHERE  p.nvar_load_worker_id = P_WORKERID
        AND    p.nvar_load_status    = 'Processing';

        SELECT p.id
        BULK COLLECT INTO v_ids
        FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
        WHERE  p.nvar_load_worker_id = P_WORKERID
        ORDER  BY p.id
        OFFSET GREATEST(NVL(P_POSITION, 0), 0) ROWS
        FETCH NEXT NVL(NULLIF(P_NVAR_BATCHSIZE, 0), 50) ROWS ONLY;

        IF v_ids.COUNT = 0 THEN
            COMMIT;
            RETURN;
        END IF;

        FORALL i IN 1 .. v_ids.COUNT
            UPDATE ns90_nvar_prepared.nvar_prep_item_receipt p
            SET    p.nvar_load_process_id = P_LOAD_PROCESS_ID,
                   p.nvar_load_driver_id  = P_DRIVER_PROCESS_ID
            WHERE  p.id                  = v_ids(i)
            AND    p.nvar_load_worker_id = P_WORKERID
            AND    p.nvar_load_status    = 'Processing';

        FOR i IN 1 .. v_ids.COUNT LOOP
            v_hdr := v_empty;
            BEGIN
                SELECT p.id, p.external_id, p.call_reference_id, p.rma_number,
                       p.store_name, p.shop_domain,
                       LOWER(TRIM(p.store_name)) || '.NVAR',
                       p.item_receipt_id, p.tranid, p.rma_id, p.rma_tranid,
                       NVL(p.retry_count, 0), p.src_system_id, p.tgt_system_id
                INTO   v_hdr.id, v_hdr.external_id, v_hdr.call_reference_id, v_hdr.rma_number,
                       v_hdr.store_name, v_hdr.shop_domain,
                       v_hdr.system_id,
                       v_hdr.item_receipt_id, v_hdr.tranid, v_hdr.rma_id, v_hdr.rma_tranid,
                       v_hdr.retry_count, v_hdr.src_system_id, v_hdr.tgt_system_id
                FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                WHERE  p.id                  = v_ids(i)
                AND    p.nvar_load_worker_id = P_WORKERID
                AND    p.nvar_load_status    = 'Processing';
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    CONTINUE;      -- finished or taken over; not sent again
            END;

            SELECT l.id, l.header_id, l.external_id, l.line_source,
                   l.item_sku, l.narvar_item_id, l.quantity, l.status,
                   l.disposition, l.reject_reason
            BULK COLLECT INTO v_hdr.items
            FROM   ns90_nvar_prepared.nvar_prep_item_receipt_line l
            WHERE  l.header_id = v_hdr.id
            AND    NVL(l.quantity, 0) > 0
            ORDER  BY DECODE(l.line_source, 'RECEIVED', 1, 2), l.id;

            O_ITEM_RECEIPTS.EXTEND;
            O_ITEM_RECEIPTS(O_ITEM_RECEIPTS.COUNT) := v_hdr;
        END LOOP;

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK;
            O_ITEM_RECEIPTS := ITEM_RECEIPT_TABLE_TYPE();
            O_STATUS        := 'E';
            O_ERROR_MSG     := SUBSTR(SQLERRM || ' | ' || DBMS_UTILITY.FORMAT_ERROR_BACKTRACE, 1, 4000);
    END RETURN_NVAR_ITEM_RECEIPT_DATA;


    /* -----------------------------------------------------------------
       3. UPDATE_BATCH_STATUS  (worker, right after each record's POST)
       ----------------------------------------------------------------- */
    PROCEDURE UPDATE_BATCH_STATUS (
        INPUT_BATCHES     IN  BATCH_UPDATE_TABLE
    ) AS
        v_now      TIMESTAMP(6) := SYS_EXTRACT_UTC(SYSTIMESTAMP);
        v_value    VARCHAR2(4000);
        v_ext_id   VARCHAR2(4000);
        v_id       NUMBER;
        v_status   VARCHAR2(50);
        v_worker   VARCHAR2(4000);
        v_problems VARCHAR2(4000);

        PROCEDURE note (p_text IN VARCHAR2) IS
        BEGIN
            v_problems := SUBSTR(v_problems || p_text || '; ', 1, 3900);
        END note;
    BEGIN
        IF INPUT_BATCHES IS NULL OR INPUT_BATCHES.COUNT = 0 THEN
            RETURN;
        END IF;

        FOR i IN 1 .. INPUT_BATCHES.COUNT LOOP
            v_value  := INITCAP(TRIM(INPUT_BATCHES(i).STATUS_VALUE));
            v_ext_id := INPUT_BATCHES(i).NVAR_EXTERNAL_ID;

            IF v_value IS NULL OR v_value NOT IN ('Success', 'Retry', 'Error', 'Failed') THEN
                note('unknown STATUS_VALUE "' || SUBSTR(INPUT_BATCHES(i).STATUS_VALUE, 1, 30)
                     || '" for ' || NVL(SUBSTR(v_ext_id, 1, 200), 'NULL'));
                CONTINUE;
            END IF;

            BEGIN
                SELECT p.id, p.nvar_load_status, p.nvar_load_worker_id
                INTO   v_id, v_status, v_worker
                FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                WHERE  p.external_id = v_ext_id
                FOR UPDATE;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    note('no prep row for NVAR_EXTERNAL_ID "' || NVL(SUBSTR(v_ext_id, 1, 200), 'NULL') || '"');
                    CONTINUE;
            END;

            SAVEPOINT before_entry;
            BEGIN
                IF v_value = 'Success' THEN
                    IF v_status IN ('Processing', 'Retry', 'Failed') THEN
                        /* Narvar accepted the call: that is final, whichever
                           worker or attempt reports it. */
                        UPDATE ns90_nvar_prepared.nvar_prep_item_receipt p
                        SET    p.nvar_load_status     = 'Success',
                               p.nvar_load_error_msg  = NULL,
                               p.nvar_response_id     = SUBSTR(INPUT_BATCHES(i).RESPONSE_ID, 1, 4000),
                               p.nvar_response        = INPUT_BATCHES(i).RESPONSE,
                               p.nvar_sync_datetime   = v_now,
                               p.next_retry_date      = NULL,
                               p.ns90_load_flag       = 'Y',
                               p.nvar_load_process_id = NVL(INPUT_BATCHES(i).PROCESS_ID, p.nvar_load_process_id),
                               p.last_update_date     = v_now
                        WHERE  p.id = v_id;
                    ELSIF v_status IN ('Ready to Sync', 'Hold') THEN
                        /* Re-prepared with newer data while this send was in
                           flight: keep the trace, the new data still goes out. */
                        UPDATE ns90_nvar_prepared.nvar_prep_item_receipt p
                        SET    p.comments = SUBSTR('Earlier send accepted by Narvar at '
                                                   || TO_CHAR(v_now, 'YYYY-MM-DD HH24:MI:SS') || ' UTC, response ID '
                                                   || NVL(INPUT_BATCHES(i).RESPONSE_ID, '-')
                                                   || ', before the row was re-prepared. ' || p.comments, 1, 4000)
                        WHERE  p.id = v_id;
                    END IF;                                -- already Success: nothing to do

                ELSIF INPUT_BATCHES(i).WORKER_ID IS NULL THEN
                    note('WORKER_ID missing on ' || v_value || ' entry for ' || SUBSTR(v_ext_id, 1, 200));

                ELSIF v_status = 'Processing' AND v_worker = INPUT_BATCHES(i).WORKER_ID THEN
                    /* Counts once: afterwards the row is no longer Processing,
                       so a replay of this entry does nothing. */
                    mark_error(v_id, v_value,
                               NVL(INPUT_BATCHES(i).ERROR_MSG, 'Narvar call failed (no message).'),
                               INPUT_BATCHES(i).PROCESS_ID, v_now);
                    IF INPUT_BATCHES(i).RESPONSE IS NOT NULL THEN
                        UPDATE ns90_nvar_prepared.nvar_prep_item_receipt p
                        SET    p.nvar_response = INPUT_BATCHES(i).RESPONSE
                        WHERE  p.id = v_id;
                    END IF;
                END IF;                                    -- other states: late or replayed entry, ignored
            EXCEPTION
                WHEN OTHERS THEN
                    ROLLBACK TO before_entry;
                    note('entry for ' || SUBSTR(v_ext_id, 1, 200) || ' not saved: ' || SUBSTR(SQLERRM, 1, 300));
            END;
        END LOOP;

        COMMIT;

        IF v_problems IS NOT NULL THEN
            RAISE_APPLICATION_ERROR(-20001,
                'UPDATE_BATCH_STATUS saved the valid entries; problems: ' || SUBSTR(v_problems, 1, 1900));
        END IF;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK;
            RAISE;
    END UPDATE_BATCH_STATUS;


    /* -----------------------------------------------------------------
       4. UPDATE_BATCH_STATUS_EXCEPTION  (worker, page-level fault)
          Same page window as RETURN_NVAR_ITEM_RECEIPT_DATA. Records whose
          result was already saved are not Processing any more and are
          left alone.
       ----------------------------------------------------------------- */
    PROCEDURE UPDATE_BATCH_STATUS_EXCEPTION (
        P_WORKER_ID       IN  VARCHAR2,
        PROCESS_ID        IN  VARCHAR2,
        STATUS_VALUE      IN  VARCHAR2,
        ERROR             IN  CLOB,
        P_WORKER_SIZE     IN  NUMBER,
        P_POSITION        IN  NUMBER
    ) AS
        v_now   TIMESTAMP(6) := SYS_EXTRACT_UTC(SYSTIMESTAMP);
        v_value VARCHAR2(30) := CASE WHEN INITCAP(TRIM(STATUS_VALUE)) = 'Failed' THEN 'Failed' ELSE 'Retry' END;
        v_error CLOB         := ERROR;
    BEGIN
        IF v_error IS NULL OR DBMS_LOB.GETLENGTH(v_error) = 0 THEN
            v_error := 'Page failed in the Narvar worker (no message).';
        END IF;

        FOR r IN (SELECT w.id
                  FROM  (SELECT p.id, p.nvar_load_status
                         FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                         WHERE  p.nvar_load_worker_id = P_WORKER_ID
                         ORDER  BY p.id
                         OFFSET GREATEST(NVL(P_POSITION, 0), 0) ROWS
                         FETCH NEXT NVL(NULLIF(P_WORKER_SIZE, 0), 50) ROWS ONLY) w
                  WHERE  w.nvar_load_status = 'Processing')
        LOOP
            mark_error(r.id, v_value, v_error, PROCESS_ID, v_now);
        END LOOP;

        COMMIT;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK;
            RAISE;
    END UPDATE_BATCH_STATUS_EXCEPTION;


    /* -----------------------------------------------------------------
       5. GET_ELIGIBLE_COUNT  (prep integration)
       ----------------------------------------------------------------- */
    PROCEDURE GET_ELIGIBLE_COUNT (
        P_TGT_SYSTEM_ID   IN  VARCHAR2,
        O_COUNT           OUT NUMBER
    ) AS
        v_now   TIMESTAMP(6) := SYS_EXTRACT_UTC(SYSTIMESTAMP);
        v_stale TIMESTAMP(6) := v_now - NUMTODSINTERVAL(c_stale_minutes, 'MINUTE');
    BEGIN
        SELECT COUNT(*)
        INTO   O_COUNT
        FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
        WHERE  p.tgt_system_id = P_TGT_SYSTEM_ID
        AND   (   p.nvar_load_status = 'Ready to Sync'
               OR (p.nvar_load_status = 'Retry'
                   AND (p.next_retry_date IS NULL OR p.next_retry_date <= v_now))
               OR (p.nvar_load_status = 'Processing'
                   AND p.last_update_date < v_stale));
    END GET_ELIGIBLE_COUNT;

END PREP_TO_NVAR_ITEM_RECEIPT_PKG;
/


/* =====================================================================
   Grants
   The OIC ADW connection user must be able to execute the package.
   Replace <OIC_ADW_USER> with the user of ADW_APP_CONN (often ADMIN,
   in which case no grant is needed).
   ===================================================================== */
-- GRANT EXECUTE ON NS90_NVAR_PREPARED.PREP_TO_NVAR_ITEM_RECEIPT_PKG TO <OIC_ADW_USER>;


/* =====================================================================
   Check compilation (expect no rows)
   ===================================================================== */
SELECT name, type, line, position, text
FROM   all_errors
WHERE  owner = 'NS90_NVAR_PREPARED'
AND    name  = 'PREP_TO_NVAR_ITEM_RECEIPT_PKG'
ORDER  BY type, sequence;
