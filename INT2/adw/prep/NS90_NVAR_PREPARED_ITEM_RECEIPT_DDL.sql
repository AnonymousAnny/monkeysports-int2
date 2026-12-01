/* =====================================================================
   MonkeySports - INT2: NetSuite RMA Item Receipt to Narvar Return Approval
   Prepared tables (ADW PREP, FLM tab "Item Receipts - Narvar")

   Schema  : NS90_NVAR_PREPARED
   Tables  : NVAR_PREP_ITEM_RECEIPT       one row per Item Receipt = one Narvar approval call
             NVAR_PREP_ITEM_RECEIPT_LINE  one row per approval items[] entry

   Sources : NS90_NS_LANDING.NS_LAND_TRANSACTION       (RECORDTYPE = 'itemreceipt')
             NS90_NS_LANDING.NS_LAND_TRANSACTION_LINE  (joined on HEADER_ID)
   Filled by NS90_NS_STAGING.NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG
   Read by  the Narvar worker (INTY.4 / INTY.5)

   Run as ADMIN with Run Script (F5).

   If the schema does not exist yet (check: SELECT username FROM all_users
   WHERE username = 'NS90_NVAR_PREPARED'), create it first as ADMIN:
     CREATE USER NS90_NVAR_PREPARED NO AUTHENTICATION;
     ALTER USER NS90_NVAR_PREPARED QUOTA UNLIMITED ON DATA;
   ===================================================================== */


/* ---------------------------------------------------------------------
   1. Header: one Narvar approval call per Item Receipt
   --------------------------------------------------------------------- */
CREATE TABLE "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT"
(
    "ID"                            NUMBER GENERATED ALWAYS AS IDENTITY NOT NULL,
    "EXTERNAL_ID"                   VARCHAR2(4000 BYTE) NOT NULL,

    -- FLM rows 1-3 (approval call)
    "CALL_REFERENCE_ID"             VARCHAR2(100 BYTE),
    "RMA_NUMBER"                    VARCHAR2(4000 BYTE),
    "STORE_NAME"                    VARCHAR2(4000 BYTE),
    "SHOP_DOMAIN"                   VARCHAR2(4000 BYTE),

    -- NetSuite references
    "ITEM_RECEIPT_ID"               NUMBER,
    "TRANID"                        VARCHAR2(4000 BYTE),
    "RMA_ID"                        NUMBER,
    "RMA_TRANID"                    VARCHAR2(4000 BYTE),
    "SUBSIDIARY"                    NUMBER,
    "LOCATION"                      NUMBER,
    "CUSTOM_ATTRIBUTES"             CLOB,

    -- Narvar load (worker) status and acknowledgement
    "NVAR_LOAD_STATUS"              VARCHAR2(50 BYTE) DEFAULT 'Ready to Sync',
    "NVAR_LOAD_ERROR_MSG"           CLOB,
    "NVAR_LOAD_PROCESS_ID"          VARCHAR2(4000 BYTE),
    "NVAR_LOAD_DRIVER_ID"           VARCHAR2(4000 BYTE),
    "NVAR_LOAD_WORKER_ID"           VARCHAR2(4000 BYTE),
    "NVAR_RESPONSE_ID"              VARCHAR2(4000 BYTE),
    "NVAR_RESPONSE"                 CLOB,
    "NVAR_SYNC_DATETIME"            TIMESTAMP(6),

    -- Retry
    "RETRY_COUNT"                   NUMBER DEFAULT 0,
    "NEXT_RETRY_DATE"               TIMESTAMP(6),
    "COMMENTS"                      VARCHAR2(4000 BYTE),

    -- Lineage (land / prep)
    "LAND_PROCESS_ID"               VARCHAR2(4000 BYTE),
    "LAND_DRIVER_ID"                VARCHAR2(4000 BYTE),
    "LAND_DATETIME"                 TIMESTAMP(6),
    "PREP_PROCESS_ID"               VARCHAR2(4000 BYTE),
    "PREP_DRIVER_ID"                VARCHAR2(4000 BYTE),
    "PREP_DATETIME"                 TIMESTAMP(6),
    "SRC_SYSTEM_ID"                 VARCHAR2(4000 BYTE),
    "TGT_SYSTEM_ID"                 VARCHAR2(4000 BYTE),
    "NS90_SOURCE_SYSTEM"            VARCHAR2(4000 BYTE),
    "NS90_SOURCE_TENANT"            VARCHAR2(4000 BYTE),
    "NS90_SOURCE_REC_ID"            VARCHAR2(4000 BYTE),
    "NS90_SOURCE_REC_NAME"          VARCHAR2(4000 BYTE),
    "NS90_LOAD_FLAG"                VARCHAR2(1 BYTE) DEFAULT 'N',
    "NS90_LOAD_JOB_ID"              VARCHAR2(4000 BYTE),
    "NS90_SOURCE_CREATE_DATE_TIME"  TIMESTAMP(6),
    "NS90_SOURCE_UPDATE_DATE_TIME"  TIMESTAMP(6),
    "LAST_UPDATE_DATE"              TIMESTAMP(6) DEFAULT SYSTIMESTAMP,

    CONSTRAINT "NVAR_PREP_IR_PK"       PRIMARY KEY ("ID"),
    CONSTRAINT "NVAR_PREP_IR_EXT_UK"   UNIQUE ("EXTERNAL_ID"),
    CONSTRAINT "NVAR_PREP_IR_JSON_CHK" CHECK ("CUSTOM_ATTRIBUTES" IS JSON)
);


/* ---------------------------------------------------------------------
   2. Lines: one approval items[] entry per row
      LINE_SOURCE = 'RECEIVED'     -> from an Item Receipt line
      LINE_SOURCE = 'NOT_RECEIVED' -> short / missing RMA quantity (FLM row 6)
   --------------------------------------------------------------------- */
CREATE TABLE "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT_LINE"
(
    "ID"                            NUMBER GENERATED ALWAYS AS IDENTITY NOT NULL,
    "HEADER_ID"                     NUMBER NOT NULL,
    "EXTERNAL_ID"                   VARCHAR2(4000 BYTE) NOT NULL,
    "LINE_SOURCE"                   VARCHAR2(20 BYTE) NOT NULL,

    -- FLM rows 4-7 (approval items[])
    "ITEM_SKU"                      VARCHAR2(4000 BYTE),
    "NARVAR_ITEM_ID"                VARCHAR2(4000 BYTE),
    "QUANTITY"                      NUMBER(10),
    "STATUS"                        VARCHAR2(50 BYTE),
    "DISPOSITION"                   VARCHAR2(4000 BYTE),
    "REJECT_REASON"                 VARCHAR2(4000 BYTE),

    -- NetSuite references
    "ITEM_RECEIPT_ID"               NUMBER,
    "ITEM_RECEIPT_LINE_SEQ"         NUMBER,
    "NS_ITEM_ID"                    NUMBER,
    "RMA_ID"                        NUMBER,
    "RMA_LINE_ID"                   NUMBER,
    "RMA_LINE_QTY"                  NUMBER,
    "QTY_RECEIVED"                  NUMBER,
    "CUSTOM_ATTRIBUTES"             CLOB,

    -- Lineage
    "LAND_PROCESS_ID"               VARCHAR2(4000 BYTE),
    "PREP_PROCESS_ID"               VARCHAR2(4000 BYTE),
    "PREP_DATETIME"                 TIMESTAMP(6),
    "SRC_SYSTEM_ID"                 VARCHAR2(4000 BYTE),
    "TGT_SYSTEM_ID"                 VARCHAR2(4000 BYTE),
    "LAST_UPDATE_DATE"              TIMESTAMP(6) DEFAULT SYSTIMESTAMP,

    CONSTRAINT "NVAR_PREP_IR_LINE_PK"       PRIMARY KEY ("ID"),
    CONSTRAINT "NVAR_PREP_IR_LINE_EXT_UK"   UNIQUE ("EXTERNAL_ID"),
    CONSTRAINT "NVAR_PREP_IR_LINE_JSON_CHK" CHECK ("CUSTOM_ATTRIBUTES" IS JSON),
    CONSTRAINT "NVAR_PREP_IR_LINE_SRC_CHK"  CHECK ("LINE_SOURCE" IN ('RECEIVED', 'NOT_RECEIVED')),
    CONSTRAINT "NVAR_PREP_IR_LINE_FK1"      FOREIGN KEY ("HEADER_ID")
        REFERENCES "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT" ("ID")
);


/* ---------------------------------------------------------------------
   3. Indexes
   --------------------------------------------------------------------- */
CREATE INDEX "NS90_NVAR_PREPARED"."NVAR_PREP_IR_N1"      ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT" ("TGT_SYSTEM_ID", "NVAR_LOAD_STATUS");
CREATE INDEX "NS90_NVAR_PREPARED"."NVAR_PREP_IR_N2"      ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT" ("ITEM_RECEIPT_ID");
CREATE INDEX "NS90_NVAR_PREPARED"."NVAR_PREP_IR_N3"      ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT" ("PREP_PROCESS_ID");
CREATE INDEX "NS90_NVAR_PREPARED"."NVAR_PREP_IR_LINE_N1" ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT_LINE" ("HEADER_ID");


/* ---------------------------------------------------------------------
   4. Grants
      NS90_NS_STAGING owns the prep package (needs DELETE to rebuild lines).
      NS90_GN_STAGING is optional - skip if that user does not exist.
   --------------------------------------------------------------------- */
GRANT SELECT, INSERT, UPDATE, DELETE ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT"      TO "NS90_NS_STAGING";
GRANT SELECT, INSERT, UPDATE, DELETE ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT_LINE" TO "NS90_NS_STAGING";
GRANT SELECT, INSERT, UPDATE ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT"      TO "NS90_GN_STAGING";
GRANT SELECT, INSERT, UPDATE ON "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT_LINE" TO "NS90_GN_STAGING";


/* ---------------------------------------------------------------------
   5. Comments
   --------------------------------------------------------------------- */
COMMENT ON TABLE  "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT"      IS 'INT2 - one Narvar return approval call per NetSuite Item Receipt';
COMMENT ON TABLE  "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT_LINE" IS 'INT2 - Narvar approval items[]: received lines and not_received RMA quantities';
COMMENT ON COLUMN "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT"."EXTERNAL_ID"       IS 'NS_LAND_TRANSACTION.NS90_ID; prevents re-preparing the same Item Receipt';
COMMENT ON COLUMN "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT"."CALL_REFERENCE_ID" IS 'FLM 2: one fixed UUIDv5 per Item Receipt (decision D-UUID): namespace NAMESPACE_URL, name urn:monkeysports:int2:itemreceipt:<SRC_SYSTEM_ID>:<ITEM_RECEIPT_ID>, lower case (NS2NVAR_LAND_TO_PREP_ITEMRECEIPT_PKG.CALL_REFERENCE_UUID); Narvar ignores a repeated value';
COMMENT ON COLUMN "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT"."NVAR_LOAD_STATUS"  IS 'Ready to Sync | Hold (data missing) | Processing | Success | Retry | Failed';
COMMENT ON COLUMN "NS90_NVAR_PREPARED"."NVAR_PREP_ITEM_RECEIPT_LINE"."LINE_SOURCE"  IS 'RECEIVED = Item Receipt line; NOT_RECEIVED = short or missing RMA quantity (FLM 6)';


/* ---------------------------------------------------------------------
   6. Verify
   --------------------------------------------------------------------- */
SELECT table_name, COUNT(*) AS column_count
FROM   all_tab_columns
WHERE  owner = 'NS90_NVAR_PREPARED'
AND    table_name IN ('NVAR_PREP_ITEM_RECEIPT', 'NVAR_PREP_ITEM_RECEIPT_LINE')
GROUP  BY table_name;

SELECT table_name, constraint_name, constraint_type
FROM   all_constraints
WHERE  owner = 'NS90_NVAR_PREPARED'
AND    table_name IN ('NVAR_PREP_ITEM_RECEIPT', 'NVAR_PREP_ITEM_RECEIPT_LINE')
ORDER  BY table_name, constraint_type;
