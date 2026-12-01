/* =====================================================================
   MonkeySports - INT2: NetSuite RMA Item Receipt to Narvar Return Approval
   Land -> Prep package

   Package : NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG
   Proc    : NS_TRANSFORM_ITEMRECEIPT_DATA   (same signature as Stussy
             NS2LOOP_LAND_TO_PREP_ITEMRECEIPT_PKG, so the prep integration
             only needs the package name changed)
   Func    : CALL_REFERENCE_UUID             (2026-12-01: the Narvar
             call_reference_id of one Item Receipt, see below)

   NetSuite fields (created by Michael Bottone, sandbox):
             custbody_mhi_ms_narvar_rma_number -> landed as $.custbody_nvar_rma_number
             custbody_mhi_ms_narvar_store      -> landed as $.custbody_nvar_store_name (list display value = Shopify handle)

   Reads   : NS90_NS_LANDING.NS_LAND_TRANSACTION       (RECORDTYPE = itemreceipt)
             NS90_NS_LANDING.NS_LAND_TRANSACTION_LINE  (joined on HEADER_ID)
   Writes  : NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
             NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE
             -> replace NS90_NVAR_PREPARED if your prepared schema differs

   Status flow
     Land header/lines : Ready to Sync | Retry -> Processing -> Success
                         (or Suppressed when already acknowledged by Narvar,
                          or Retry / Failed on error)
     Prep header       : Ready to Sync  -> picked by the Narvar worker
                         Hold           -> data missing; never sent
                         (Success / Failed set by the worker)

   call_reference_id (FLM 2; decision D-UUID, 2026-12-01)
     Narvar's approval API (POST /merchant/returns/approval) requires a
     UUID and ignores further updates that repeat a call_reference_id.
     CALL_REFERENCE_UUID gives every Item Receipt one fixed UUID, version 5
     (RFC 9562: SHA-1, name-based) in the standard namespace NAMESPACE_URL
     6ba7b811-9dad-11d1-80b4-00c04fd430c8, with the name
       urn:monkeysports:int2:itemreceipt:<SRC_SYSTEM_ID>:<internal ID>
     e.g. 5318183-sb1.NS + 29804 -> ba67d5fc-ea1a-559e-8442-5dedfcc44b15.
     Re-landing or re-preparing a receipt gives the same UUID; another
     receipt, or the same internal ID in another NetSuite account, gives
     another one. Anyone can check a value in Python:
       uuid.uuid5(uuid.NAMESPACE_URL,
                  'urn:monkeysports:int2:itemreceipt:5318183-sb1.NS:29804')
     Read-only test after compiling: CALL_REFERENCE_UUID_TEST.sql

   Fixes vs the Stussy package
     1. o_target_count is set
     2. records missing mandatory data are put on Hold with a reason,
        never silently marked Success
     3. Retry rows are picked up again (up to c_max_retry)
     4. no numeric conversion of free text (no batch failure on one value)
     5. WHEN MATCHED refreshes all business columns
     6. error handler only touches this record type / target, and commits
     7. one record type parameter used consistently
     8. source create/update dates carried from NetSuite
     9. (2026-11-30) a header whose prep row is Processing (being sent to
        Narvar) is not claimed, so an in-flight send is never re-prepared
    10. (2026-11-30) every DML statement runs serially (NO_PARALLEL /
        DISABLE_PARALLEL_DML hints): ADW's MEDIUM/HIGH services enable
        parallel DML, and later statements read tables changed earlier in
        this transaction (ORA-12838 / ORA-12860 once tables grow)
    11. (2026-12-01) call_reference_id = CALL_REFERENCE_UUID(SRC_SYSTEM_ID,
        ID), a UUIDv5 per Item Receipt, instead of the internal ID as text
        (decision D-UUID). Nothing else changed: a prep row gets the UUID
        the next time its receipt is prepared, and a Success row keeps the
        value it was sent with (WHEN MATCHED skips it).
   ===================================================================== */

CREATE OR REPLACE PACKAGE NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG AS

    PROCEDURE ns_transform_itemreceipt_data (
        o_status          OUT VARCHAR2,   -- 'S' success, 'E' error
        o_message         OUT VARCHAR2,
        o_source_count    OUT NUMBER,     -- land headers picked up
        o_target_count    OUT NUMBER,     -- prep headers created / refreshed
        p_load_type       IN  VARCHAR2,
        p_prep_process_id IN  VARCHAR2,
        p_prep_driver_id  IN  VARCHAR2,
        p_source_tenant   IN  VARCHAR2,
        p_src_system_id   IN  VARCHAR2,
        p_src_record_type IN  VARCHAR2,   -- 'itemreceipt'
        p_tgt_system_id   IN  VARCHAR2,
        p_data_domain     IN  VARCHAR2,
        p_job_id          IN  VARCHAR2
    );

    /* call_reference_id of the Narvar approval call for one Item Receipt
       (FLM 2; decision D-UUID, 2026-12-01): UUID version 5 (RFC 9562,
       SHA-1, name-based) in namespace NAMESPACE_URL
       (6ba7b811-9dad-11d1-80b4-00c04fd430c8), with the name
         'urn:monkeysports:int2:itemreceipt:' || p_src_system_id || ':' || p_item_receipt_id
       Returns lower case 8-4-4-4-12 text, version 5, RFC variant (10xx);
       Python gives the same value: uuid.uuid5(uuid.NAMESPACE_URL, name).
       Same inputs -> same UUID, so a receipt keeps its call_reference_id
       through re-landing, re-prep and retries.
       NULL handling: a NULL or blank p_src_system_id, or a NULL
       p_item_receipt_id, returns NULL. A UUID made from a missing part
       would be shared by every receipt missing that part, and Narvar
       would ignore all but the first of them.
       Public because the MERGE in ns_transform_itemreceipt_data calls it
       from SQL (a private function raises PLS-00231 there). */
    FUNCTION call_reference_uuid (
        p_src_system_id   IN  VARCHAR2,   -- NS_LAND_TRANSACTION.SRC_SYSTEM_ID as landed, e.g. '5318183-sb1.NS' (case-sensitive)
        p_item_receipt_id IN  NUMBER      -- NetSuite Item Receipt internal ID (NS_LAND_TRANSACTION.ID), e.g. 29804
    ) RETURN VARCHAR2 DETERMINISTIC;

END NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG;
/


CREATE OR REPLACE PACKAGE BODY NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG AS

    c_max_retry CONSTANT PLS_INTEGER := 5;

    /* call_reference_uuid: RFC 9562 NAMESPACE_URL (6ba7b811-9dad-11d1-80b4-00c04fd430c8)
       as hex, and the name prefix. Changing either one changes the
       call_reference_id of every Item Receipt. Both are plain literals
       (compile-time constants), so the package stays stateless and a
       recompile does not raise ORA-04068 in pooled OIC sessions. */
    c_uuid_namespace_hex CONSTANT VARCHAR2(32) := '6BA7B8119DAD11D180B400C04FD430C8';
    c_uuid_name_prefix   CONSTANT VARCHAR2(50) := 'urn:monkeysports:int2:itemreceipt:';

    FUNCTION call_reference_uuid (
        p_src_system_id   IN  VARCHAR2,
        p_item_receipt_id IN  NUMBER
    ) RETURN VARCHAR2 DETERMINISTIC
    IS
        v_uuid VARCHAR2(36);
    BEGIN
        IF TRIM(p_src_system_id) IS NULL OR p_item_receipt_id IS NULL THEN
            RETURN NULL;
        END IF;

        /* RFC 9562 5.5: SHA-1 over the 16 namespace bytes followed by the
           name in UTF-8; keep the first 16 bytes (32 hex digits) and set
             hex digit 13 to 5                   (version 5)
             hex digit 17 to 8, 9, a or b        (variant 10xx; its two
                                                  low bits are kept)
           STANDARD_HASH exists only in SQL, hence the SELECT from dual.
           The ID is written as plain digits with '.' as the decimal
           separator, so session NLS settings never change the name. */
        SELECT SUBSTR(x.hx, 1, 8)
               || '-' || SUBSTR(x.hx, 9, 4)
               || '-' || '5' || SUBSTR(x.hx, 14, 3)
               || '-' || SUBSTR('89ab', MOD(INSTR('0123456789abcdef', SUBSTR(x.hx, 17, 1)) - 1, 4) + 1, 1)
                      || SUBSTR(x.hx, 18, 3)
               || '-' || SUBSTR(x.hx, 21, 12)
        INTO   v_uuid
        FROM  (SELECT LOWER(RAWTOHEX(STANDARD_HASH(
                          UTL_RAW.CONCAT(HEXTORAW(c_uuid_namespace_hex),
                                         UTL_I18N.STRING_TO_RAW(
                                             c_uuid_name_prefix || p_src_system_id || ':'
                                             || TO_CHAR(p_item_receipt_id, 'TM9', 'NLS_NUMERIC_CHARACTERS = ''.,'''),
                                             'AL32UTF8')),
                          'SHA1'))) AS hx
               FROM   dual) x;

        RETURN v_uuid;
    END call_reference_uuid;

    PROCEDURE ns_transform_itemreceipt_data (
        o_status          OUT VARCHAR2,
        o_message         OUT VARCHAR2,
        o_source_count    OUT NUMBER,
        o_target_count    OUT NUMBER,
        p_load_type       IN  VARCHAR2,
        p_prep_process_id IN  VARCHAR2,
        p_prep_driver_id  IN  VARCHAR2,
        p_source_tenant   IN  VARCHAR2,
        p_src_system_id   IN  VARCHAR2,
        p_src_record_type IN  VARCHAR2,
        p_tgt_system_id   IN  VARCHAR2,
        p_data_domain     IN  VARCHAR2,
        p_job_id          IN  VARCHAR2
    ) AS
        v_record_type  VARCHAR2(100) := NVL(p_src_record_type, 'itemreceipt');
        v_process_id   VARCHAR2(4000) := NVL(p_prep_process_id, 'PREP-' || TO_CHAR(SYSTIMESTAMP, 'YYYYMMDDHH24MISSFF3'));
        v_now          TIMESTAMP(6)  := SYSTIMESTAMP;
        v_suppressed   NUMBER := 0;
        v_held         NUMBER := 0;
        v_lines        NUMBER := 0;
        v_not_received NUMBER := 0;
        v_err          VARCHAR2(4000);
    BEGIN
        o_status       := 'S';
        o_source_count := 0;
        o_target_count := 0;

        /* -------------------------------------------------------------
           1. Claim eligible land headers
              A header whose prep row is being sent to Narvar right now
              (Processing) is left for a later run: re-preparing it now
              would send it twice and drop the first worker's result.
           ------------------------------------------------------------- */
        UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ ns90_ns_landing.ns_land_transaction h
        SET    h.prep_status      = 'Processing',
               h.prep_error_msg   = NULL,
               h.last_update_date = v_now
        WHERE  h.recordtype    = v_record_type
        AND    h.src_system_id = p_src_system_id
        AND    h.tgt_system_id = p_tgt_system_id
        AND    (h.prep_status IS NULL OR h.prep_status IN ('Ready to Sync', 'Retry'))
        AND    NOT EXISTS (SELECT 1
                           FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                           WHERE  p.external_id      = h.ns90_id
                           AND    p.nvar_load_status = 'Processing');

        o_source_count := SQL%ROWCOUNT;

        IF o_source_count = 0 THEN
            o_message := 'No item receipts to prepare.';
            COMMIT;
            RETURN;
        END IF;

        /* -------------------------------------------------------------
           2. Exactly once: suppress receipts already acknowledged by Narvar
           ------------------------------------------------------------- */
        UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ ns90_ns_landing.ns_land_transaction h
        SET    h.prep_status      = 'Suppressed',
               h.prep_error_msg   = 'Already acknowledged by Narvar; not prepared again.',
               h.last_update_date = v_now
        WHERE  h.prep_status   = 'Processing'
        AND    h.recordtype    = v_record_type
        AND    h.src_system_id = p_src_system_id
        AND    h.tgt_system_id = p_tgt_system_id
        AND    EXISTS (SELECT 1
                       FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                       WHERE  p.external_id      = h.ns90_id
                       AND    p.nvar_load_status = 'Success');

        v_suppressed := SQL%ROWCOUNT;

        /* -------------------------------------------------------------
           3. Prep headers (one Narvar approval call per Item Receipt)
           ------------------------------------------------------------- */
        MERGE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ INTO ns90_nvar_prepared.nvar_prep_item_receipt tgt
        USING (
            SELECT h.ns90_id                                                                AS external_id,
                   /* FLM 2: one fixed UUIDv5 per Item Receipt (decision D-UUID) */
                   call_reference_uuid(h.src_system_id, h.id)                               AS call_reference_id,
                   JSON_VALUE(h.custom_attributes, '$.custbody_nvar_rma_number')            AS rma_number,
                   JSON_VALUE(h.custom_attributes, '$.custbody_nvar_store_name')            AS store_name,
                   /* Store list value = Shopify handle (customlist_mhi_ms_narvar_store),
                      e.g. hockey-monkey-us-staging -> hockey-monkey-us-staging.myshopify.com */
                   CASE WHEN JSON_VALUE(h.custom_attributes, '$.custbody_nvar_store_name') IS NOT NULL
                        THEN LOWER(TRIM(JSON_VALUE(h.custom_attributes, '$.custbody_nvar_store_name'))) || '.myshopify.com'
                   END                                                                      AS shop_domain,
                   h.id                                                                     AS item_receipt_id,
                   h.tranid                                                                 AS tranid,
                   JSON_VALUE(h.custom_attributes, '$.custbody_nvar_created_from' RETURNING NUMBER NULL ON ERROR) AS rma_id,
                   JSON_VALUE(h.custom_attributes, '$.custbody_nvar_rma_tranid')            AS rma_tranid,
                   JSON_VALUE(h.custom_attributes, '$.custbody_nvar_subsidiary' RETURNING NUMBER NULL ON ERROR)   AS subsidiary,
                   JSON_VALUE(h.custom_attributes, '$.custbody_nvar_location' RETURNING NUMBER NULL ON ERROR)     AS location,
                   NVL(h.custom_attributes, '{}')                                           AS custom_attributes,
                   h.land_process_id, h.land_driver_id, h.land_datetime,
                   h.src_system_id, h.tgt_system_id,
                   SUBSTR(h.src_system_id, 1, INSTR(h.src_system_id || '.', '.') - 1)       AS ns90_source_tenant,
                   h.createddate, h.lastmodifieddate
            FROM   ns90_ns_landing.ns_land_transaction h
            WHERE  h.prep_status   = 'Processing'
            AND    h.recordtype    = v_record_type
            AND    h.src_system_id = p_src_system_id
            AND    h.tgt_system_id = p_tgt_system_id
        ) src
        ON (tgt.external_id = src.external_id)
        WHEN MATCHED THEN UPDATE SET
               tgt.call_reference_id            = src.call_reference_id,
               tgt.rma_number                   = src.rma_number,
               tgt.store_name                   = src.store_name,
               tgt.shop_domain                  = src.shop_domain,
               tgt.item_receipt_id              = src.item_receipt_id,
               tgt.tranid                       = src.tranid,
               tgt.rma_id                       = src.rma_id,
               tgt.rma_tranid                   = src.rma_tranid,
               tgt.subsidiary                   = src.subsidiary,
               tgt.location                     = src.location,
               tgt.custom_attributes            = src.custom_attributes,
               tgt.nvar_load_status             = 'Ready to Sync',
               tgt.nvar_load_error_msg          = NULL,
               tgt.retry_count                  = 0,
               tgt.next_retry_date              = NULL,
               tgt.land_process_id              = src.land_process_id,
               tgt.land_driver_id               = src.land_driver_id,
               tgt.land_datetime                = src.land_datetime,
               tgt.prep_process_id              = v_process_id,
               tgt.prep_driver_id               = p_prep_driver_id,
               tgt.prep_datetime                = v_now,
               tgt.src_system_id                = src.src_system_id,
               tgt.tgt_system_id                = src.tgt_system_id,
               tgt.ns90_source_system           = src.src_system_id,
               tgt.ns90_source_tenant           = src.ns90_source_tenant,
               tgt.ns90_source_rec_id           = TO_CHAR(src.item_receipt_id),
               tgt.ns90_source_rec_name         = src.tranid,
               tgt.ns90_load_job_id             = p_job_id,
               tgt.ns90_source_create_date_time = src.createddate,
               tgt.ns90_source_update_date_time = src.lastmodifieddate,
               tgt.last_update_date             = v_now
            WHERE NVL(tgt.nvar_load_status, 'x') <> 'Success'
        WHEN NOT MATCHED THEN INSERT (
               external_id, call_reference_id, rma_number, store_name, shop_domain,
               item_receipt_id, tranid, rma_id, rma_tranid, subsidiary, location, custom_attributes,
               nvar_load_status, retry_count,
               land_process_id, land_driver_id, land_datetime,
               prep_process_id, prep_driver_id, prep_datetime,
               src_system_id, tgt_system_id,
               ns90_source_system, ns90_source_tenant, ns90_source_rec_id, ns90_source_rec_name,
               ns90_load_flag, ns90_load_job_id, ns90_source_create_date_time, ns90_source_update_date_time,
               last_update_date)
        VALUES (
               src.external_id, src.call_reference_id, src.rma_number, src.store_name, src.shop_domain,
               src.item_receipt_id, src.tranid, src.rma_id, src.rma_tranid, src.subsidiary, src.location, src.custom_attributes,
               'Ready to Sync', 0,
               src.land_process_id, src.land_driver_id, src.land_datetime,
               v_process_id, p_prep_driver_id, v_now,
               src.src_system_id, src.tgt_system_id,
               src.src_system_id, src.ns90_source_tenant, TO_CHAR(src.item_receipt_id), src.tranid,
               'N', p_job_id, src.createddate, src.lastmodifieddate,
               v_now);

        o_target_count := SQL%ROWCOUNT;

        /* -------------------------------------------------------------
           4. Rebuild lines for the headers prepared in this run
           ------------------------------------------------------------- */
        DELETE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ FROM ns90_nvar_prepared.nvar_prep_item_receipt_line l
        WHERE  l.header_id IN (SELECT p.id
                               FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                               WHERE  p.prep_process_id = v_process_id);

        /* 4a. RECEIVED lines: one approval items[] entry per Item Receipt line */
        INSERT /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ INTO ns90_nvar_prepared.nvar_prep_item_receipt_line (
               header_id, external_id, line_source,
               item_sku, narvar_item_id, quantity, status, disposition, reject_reason,
               item_receipt_id, item_receipt_line_seq, ns_item_id,
               rma_id, rma_line_id, rma_line_qty, qty_received, custom_attributes,
               land_process_id, prep_process_id, prep_datetime,
               src_system_id, tgt_system_id, last_update_date)
        SELECT p.id,
               l.ns90_id,
               'RECEIVED',
               JSON_VALUE(l.custom_attributes, '$.custcol_nvar_sku'),
               CAST(NULL AS VARCHAR2(4000)),                                  -- Narvar item_id lookup (optional, FLM 5)
               ROUND(l.quantity),
               /* Disposition -> Narvar item status (FLM 7, IDD 2.2.2).
                  Exact Narvar states are accepted as-is; IDD display names
                  are mapped. Replace with Danny's list / the disposition
                  lookup when available. Unknown or empty -> NULL -> Hold. */
               CASE
                   WHEN d.disp IS NULL THEN NULL
                   WHEN LOWER(d.disp) IN ('approved', 'approved_no_restock', 'rejected', 'not_received',
                                          'invalid_item', 'claim', 'exception') THEN LOWER(d.disp)
                   WHEN LOWER(d.disp) = 'received - restock'                 THEN 'approved'
                   WHEN LOWER(d.disp) = 'received - no restock'              THEN 'approved_no_restock'
                   WHEN LOWER(d.disp) = 'received - rejected or damaged'     THEN 'rejected'
                   WHEN LOWER(d.disp) = 'not received or short quantity'     THEN 'not_received'
                   WHEN LOWER(d.disp) = 'received - unidentified item'       THEN 'invalid_item'
                   WHEN LOWER(d.disp) = 'received - carrier damage claim'    THEN 'claim'
                   WHEN LOWER(d.disp) = 'received - exception hold'          THEN 'exception'
                   ELSE NULL
               END,
               d.disp_raw,
               JSON_VALUE(l.custom_attributes, '$.custcol_narvar_reject_reason'),
               l.transaction,
               l.linesequencenumber,
               l.item,
               p.rma_id,
               JSON_VALUE(l.custom_attributes, '$.custcol_nvar_rma_line_id'  RETURNING NUMBER NULL ON ERROR),
               JSON_VALUE(l.custom_attributes, '$.custcol_nvar_rma_line_qty' RETURNING NUMBER NULL ON ERROR),
               l.quantity,
               NVL(l.custom_attributes, '{}'),
               l.land_process_id,
               v_process_id,
               v_now,
               l.src_system_id,
               l.tgt_system_id,
               v_now
        FROM   ns90_ns_landing.ns_land_transaction_line l
        JOIN   ns90_ns_landing.ns_land_transaction h       ON h.ns90_id    = l.header_id
        JOIN   ns90_nvar_prepared.nvar_prep_item_receipt p ON p.external_id = h.ns90_id
        CROSS APPLY (
               SELECT JSON_VALUE(l.custom_attributes, '$.custcol_nvar_disposition') AS disp_raw,
                      TRIM(REPLACE(REPLACE(JSON_VALUE(l.custom_attributes, '$.custcol_nvar_disposition'),
                                           UNISTR('\2014'), '-'), UNISTR('\2013'), '-'))  AS disp
               FROM dual) d
        WHERE  p.prep_process_id = v_process_id
        AND    NVL(l.quantity, 0) > 0;

        v_lines := SQL%ROWCOUNT;

        /* 4b. NOT_RECEIVED lines: authorised RMA quantity not received on this
               Item Receipt (FLM 6). Computed per Item Receipt; revisit once the
               multiple-receipts-per-RMA rule is decided (IDD 2.2.5). */
        INSERT /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ INTO ns90_nvar_prepared.nvar_prep_item_receipt_line (
               header_id, external_id, line_source,
               item_sku, quantity, status,
               item_receipt_id, ns_item_id,
               rma_id, rma_line_id, rma_line_qty, qty_received, custom_attributes,
               prep_process_id, prep_datetime, src_system_id, tgt_system_id, last_update_date)
        SELECT x.header_id,
               p.external_id || '_NR_' || x.rma_line_id,
               'NOT_RECEIVED',
               x.item_sku,
               x.rma_qty - x.qty_recv,
               'not_received',
               p.item_receipt_id,
               x.ns_item_id,
               p.rma_id,
               x.rma_line_id,
               x.rma_qty,
               x.qty_recv,
               '{}',
               v_process_id, v_now, p.src_system_id, p.tgt_system_id, v_now
        FROM  (SELECT l.header_id, l.rma_line_id,
                      MAX(l.rma_line_qty)  AS rma_qty,
                      SUM(l.qty_received)  AS qty_recv,
                      MAX(l.item_sku)      AS item_sku,
                      MAX(l.ns_item_id)    AS ns_item_id
               FROM   ns90_nvar_prepared.nvar_prep_item_receipt_line l
               WHERE  l.line_source     = 'RECEIVED'
               AND    l.prep_process_id = v_process_id
               AND    l.rma_line_id IS NOT NULL
               AND    l.rma_line_qty IS NOT NULL
               GROUP  BY l.header_id, l.rma_line_id) x
        JOIN   ns90_nvar_prepared.nvar_prep_item_receipt p ON p.id = x.header_id
        WHERE  x.rma_qty > x.qty_recv;

        v_not_received := SQL%ROWCOUNT;

        /* -------------------------------------------------------------
           5. Validation: anything the Narvar call cannot do without -> Hold
           ------------------------------------------------------------- */
        UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ ns90_nvar_prepared.nvar_prep_item_receipt p
        SET    p.nvar_load_status    = 'Hold',
               p.nvar_load_error_msg = RTRIM(
                      CASE WHEN p.rma_number  IS NULL THEN 'Narvar RMA number missing; ' END
                   || CASE WHEN p.shop_domain IS NULL THEN 'Narvar store missing; ' END
                   || CASE WHEN NOT EXISTS (SELECT 1 FROM ns90_nvar_prepared.nvar_prep_item_receipt_line l
                                            WHERE l.header_id = p.id)
                           THEN 'No item lines; ' END
                   || CASE WHEN EXISTS (SELECT 1 FROM ns90_nvar_prepared.nvar_prep_item_receipt_line l
                                        WHERE l.header_id = p.id AND (l.status IS NULL OR l.item_sku IS NULL))
                           THEN 'Line status (disposition) or SKU missing; ' END,
                   '; '),
               p.last_update_date    = v_now
        WHERE  p.prep_process_id  = v_process_id
        AND    p.nvar_load_status = 'Ready to Sync'
        AND   (   p.rma_number  IS NULL
               OR p.shop_domain IS NULL
               OR NOT EXISTS (SELECT 1 FROM ns90_nvar_prepared.nvar_prep_item_receipt_line l
                              WHERE l.header_id = p.id)
               OR EXISTS     (SELECT 1 FROM ns90_nvar_prepared.nvar_prep_item_receipt_line l
                              WHERE l.header_id = p.id AND (l.status IS NULL OR l.item_sku IS NULL)));

        v_held := SQL%ROWCOUNT;

        /* -------------------------------------------------------------
           6. Close the land rows
           ------------------------------------------------------------- */
        UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ ns90_ns_landing.ns_land_transaction_line l
        SET    l.prep_status      = (SELECT DECODE(h.prep_status, 'Suppressed', 'Suppressed', 'Success')
                                     FROM   ns90_ns_landing.ns_land_transaction h
                                     WHERE  h.ns90_id = l.header_id),
               l.prep_error_msg   = NULL,
               l.last_update_date = v_now
        WHERE  l.header_id IN (SELECT h.ns90_id
                               FROM   ns90_ns_landing.ns_land_transaction h
                               WHERE  h.prep_status IN ('Processing', 'Suppressed')
                               AND    h.recordtype    = v_record_type
                               AND    h.src_system_id = p_src_system_id
                               AND    h.tgt_system_id = p_tgt_system_id
                               AND    h.last_update_date = v_now);

        UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ ns90_ns_landing.ns_land_transaction h
        SET    h.prep_status      = 'Success',
               h.prep_error_msg   = NULL,
               h.retry_count      = NULL,
               h.next_retry_date  = NULL,
               h.last_update_date = v_now
        WHERE  h.prep_status   = 'Processing'
        AND    h.recordtype    = v_record_type
        AND    h.src_system_id = p_src_system_id
        AND    h.tgt_system_id = p_tgt_system_id;

        o_message := o_target_count || ' item receipt(s) prepared; '
                  || v_lines || ' received line(s); '
                  || v_not_received || ' not_received line(s); '
                  || v_held || ' on Hold; '
                  || v_suppressed || ' suppressed (already acknowledged).';
        COMMIT;

    EXCEPTION
        WHEN OTHERS THEN
            v_err := SUBSTR(SQLERRM || ' | ' || DBMS_UTILITY.FORMAT_ERROR_BACKTRACE, 1, 4000);
            ROLLBACK;

            /* The rollback returned the claimed rows to their previous status;
               mark them Retry (or Failed after c_max_retry attempts). */
            UPDATE /*+ NO_PARALLEL DISABLE_PARALLEL_DML */ ns90_ns_landing.ns_land_transaction h
            SET    h.retry_count      = TO_CHAR(NVL(TO_NUMBER(h.retry_count DEFAULT 0 ON CONVERSION ERROR), 0) + 1),
                   h.prep_status      = CASE WHEN NVL(TO_NUMBER(h.retry_count DEFAULT 0 ON CONVERSION ERROR), 0) + 1 >= c_max_retry
                                             THEN 'Failed' ELSE 'Retry' END,
                   h.next_retry_date  = TO_CHAR(SYSTIMESTAMP, 'YYYY-MM-DD"T"HH24:MI:SS'),
                   h.prep_error_msg   = v_err,
                   h.last_update_date = SYSTIMESTAMP
            WHERE  h.recordtype    = v_record_type
            AND    h.src_system_id = p_src_system_id
            AND    h.tgt_system_id = p_tgt_system_id
            AND    (h.prep_status IS NULL OR h.prep_status IN ('Ready to Sync', 'Retry'))
            AND    NOT EXISTS (SELECT 1
                               FROM   ns90_nvar_prepared.nvar_prep_item_receipt p
                               WHERE  p.external_id      = h.ns90_id
                               AND    p.nvar_load_status = 'Processing');

            COMMIT;
            o_status  := 'E';
            o_message := v_err;
    END ns_transform_itemreceipt_data;

END NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG;
/


/* =====================================================================
   Grants the package owner (NS90_NS_STAGING) needs - direct grants,
   because package code does not use roles.
   Land tables already grant SELECT/INSERT/UPDATE to NS90_NS_STAGING.
   ===================================================================== */
GRANT SELECT, INSERT, UPDATE, DELETE ON NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT      TO NS90_NS_STAGING;
GRANT SELECT, INSERT, UPDATE, DELETE ON NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE TO NS90_NS_STAGING;


/* =====================================================================
   Check compilation (then run CALL_REFERENCE_UUID_TEST.sql, read-only)
   ===================================================================== */
SELECT name, type, line, position, text
FROM   all_errors
WHERE  owner = 'NS90_NS_STAGING'
AND    name  = 'NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG'
ORDER  BY type, sequence;

