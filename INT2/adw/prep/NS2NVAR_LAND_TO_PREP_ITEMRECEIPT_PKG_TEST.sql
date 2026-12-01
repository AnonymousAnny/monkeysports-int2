/* =====================================================================
   Grants the package owner (NS90_NS_STAGING) needs - direct grants,
   because package code does not use roles.
   Land tables already grant SELECT/INSERT/UPDATE to NS90_NS_STAGING.
   ===================================================================== */
GRANT SELECT, INSERT, UPDATE, DELETE ON NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT      TO NS90_NS_STAGING;
GRANT SELECT, INSERT, UPDATE, DELETE ON NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE TO NS90_NS_STAGING;


/* =====================================================================
   Check compilation
   ===================================================================== */
SELECT name, type, line, position, text
FROM   all_errors
WHERE  owner = 'NS90_NS_STAGING'
AND    name  = 'NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG'
ORDER  BY type, sequence;


/* =====================================================================
   Manual test (SQL Developer: View > DBMS Output, then run as script)
   ===================================================================== */
SET SERVEROUTPUT ON
DECLARE
    v_status  VARCHAR2(10);
    v_message VARCHAR2(4000);
    v_src     NUMBER;
    v_tgt     NUMBER;
BEGIN
    NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.ns_transform_itemreceipt_data(
        o_status          => v_status,
        o_message         => v_message,
        o_source_count    => v_src,
        o_target_count    => v_tgt,
        p_load_type       => 'Incremental',
        p_prep_process_id => 'MANUAL-TEST-001',
        p_prep_driver_id  => 'MANUAL-TEST',
        p_source_tenant   => '5318183-sb1',
        p_src_system_id   => '5318183-sb1.NS',
        p_src_record_type => 'itemreceipt',
        p_tgt_system_id   => 'monkey-sports-sbx.ADW',
        p_data_domain     => 'ItemReceipt',
        p_job_id          => 'MANUAL-TEST');
    DBMS_OUTPUT.PUT_LINE('Status : ' || v_status);
    DBMS_OUTPUT.PUT_LINE('Source : ' || v_src || '   Target: ' || v_tgt);
    DBMS_OUTPUT.PUT_LINE('Message: ' || v_message);
END;
/


/* =====================================================================
   Verify
   ===================================================================== */
-- Prep headers: expect 6, all Hold (RMA number / shop domain / disposition not available yet)
SELECT id, external_id, call_reference_id, tranid, rma_tranid, rma_number, shop_domain,
       nvar_load_status, nvar_load_error_msg
FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT
ORDER  BY item_receipt_id;

-- Prep lines: expect 14 RECEIVED, 0 NOT_RECEIVED
SELECT h.tranid, l.line_source, l.item_sku, l.quantity, l.status, l.rma_line_id, l.rma_line_qty, l.qty_received
FROM   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT_LINE l
JOIN   NS90_NVAR_PREPARED.NVAR_PREP_ITEM_RECEIPT h ON h.id = l.header_id
ORDER  BY h.item_receipt_id, l.item_receipt_line_seq;

-- Land rows: expect PREP_STATUS = Success on 6 headers and 14 lines
SELECT prep_status, COUNT(*) FROM ns90_ns_landing.ns_land_transaction
WHERE  recordtype = 'itemreceipt' AND tgt_system_id = 'monkey-sports-sbx.ADW' GROUP BY prep_status;

SELECT l.prep_status, COUNT(*)
FROM   ns90_ns_landing.ns_land_transaction_line l
JOIN   ns90_ns_landing.ns_land_transaction h ON h.ns90_id = l.header_id
WHERE  h.recordtype = 'itemreceipt' AND h.tgt_system_id = 'monkey-sports-sbx.ADW'
GROUP  BY l.prep_status;


/* =====================================================================
   Re-run the test (puts the land rows back to Ready to Sync)
   ===================================================================== */
-- UPDATE ns90_ns_landing.ns_land_transaction SET prep_status = 'Ready to Sync'
-- WHERE  recordtype = 'itemreceipt' AND tgt_system_id = 'monkey-sports-sbx.ADW';
-- UPDATE ns90_ns_landing.ns_land_transaction_line l SET prep_status = 'Ready to Sync'
-- WHERE  l.header_id IN (SELECT ns90_id FROM ns90_ns_landing.ns_land_transaction
--                        WHERE recordtype = 'itemreceipt' AND tgt_system_id = 'monkey-sports-sbx.ADW');
-- COMMIT;
