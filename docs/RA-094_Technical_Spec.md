---
title: "RA-094 – EWM USDA Stamp and Bilingual Label Printing"
subtitle: "Technical Specification (derived from FS v1.0)"
---

# Document Version History

| Version | Date | Author | Description |
|---|---|---|---|
| 0.1 | 11/28/2026 | Claude Code (draft) | Initial technical design derived from FS RA-094 v1.0, with reference implementation |

**Status:** draft for review. Open functional decisions are listed in *RA-094_FS_Review.md*. Where this design had to assume something, the assumption is marked **[Assumption]** and cross-referenced to the review item.

# 1. Object Overview

| | |
|---|---|
| **Object ID** | RA-094 |
| **Title** | EWM USDA Stamp and Bilingual Label Printing – SAP Fiori Application |
| **Business process** | EWM Outbound Shipping / Export Label Printing |
| **Technology** | Freestyle SAPUI5 app (min. UI5 1.120) · RAP OData V4 service · classic ABAP (S/4HANA, Standard ABAP language version) · SAP Integration Suite · BarTender |
| **Launchpad** | Tile "Export Labeling", intent `ExportLabel-print` (FS: transaction ZEXPLBL) |
| **Package** | `ZEXPLBL` |
| **Source** | Repository folders `fiori-app/` (UI), `abap/src/` (backend), `docs/` (this document) |

# 2. Architecture

```
 Fiori Launchpad
   └─ SAPUI5 app zexplbl (DynamicPage · TreeTable · footer print options)
        │  OData V4  /sap/opu/odata4/sap/zui_explbl_o4/srvd/sap/zui_explbl/0001/
        ▼
 Service ZUI_EXPLBL (binding ZUI_EXPLBL_O4)
   ├─ Item          custom entity ZC_EXPLBL_Item ──► ZCL_EXPLBL_ITEM_QUERY ──► ZCL_EXPLBL_DATA
   │                                                    (/SCWM/CL_DLV_MANAGEMENT_PRD, /SCDL/DB_*, MCH1, BUT020/ADRC)
   ├─ Printer       ZC_EXPLBL_Printer (table ZEXPLBL_PRN)
   ├─ Warehouse     ZC_EXPLBL_Warehouse (/SCWM/T300, ZEXPLBL_WHPL)
   ├─ Country       ZC_EXPLBL_Country (I_CountryText)
   └─ PrintRequest  ZC_EXPLBL_PrintRequest (table ZEXPLBL_LOG)
          static action submitPrint ──► validations ──► ZCL_EXPLBL_PAYLOAD (JSON)
          save sequence ──► ZCL_EXPLBL_CPI_CLIENT ──► SM59 ZEXPLBL_CPI ──► Integration Suite iFlow ──► BarTender
```

**Design decisions**

1. **Custom entity plus a client-side tree.** The backend returns flat product rows (key: delivery + level-0 item). The app groups them into TU → Delivery → Product. This keeps the OData model simple and handles the "Unassigned Deliveries" group without hierarchy annotations.
2. **One action call per product.** FS §2 asks for "individual JSON payloads per product". Each call creates one log row with its own RequestID, so a failure affects only that product and can be retried on its own.
3. **Integration Suite call in the save sequence.** The action validates, builds the JSON and buffers a log row with status `New`. The unmanaged save (`save_modified`) posts to Integration Suite and persists the row with the result. The app then re-reads `PrintRequest(<id>)` to show the final status. This follows the RAP rule that the interaction phase has no side effects.
4. **The server re-reads all print content.** The client sends only keys, printer, plant and quantity. Dates, batches, certificate and addresses are re-read in the action, so a manipulated client cannot print wrong data.

# 3. Data Dictionary

## 3.1 ZEXPLBL_PRN – printer configuration (FS §12.4 "Custom Z Table for printers")

| Field | Type | Key | Description |
|---|---|---|---|
| CLIENT | CLNT | X | |
| ZLGNUM | /SCWM/LGNUM | X | Warehouse number (the "plant" in the footer). **[Assumption, review A3]** |
| ZPTYPE | ZEXPLBL_PTYPE (CHAR 2, fixed values 01 USDA Stamp, 02 Multilingual Label) | X | Print type. Only the code is shown; the description is for value help |
| ZPRNTN | ZEXPLBL_PRNTN (CHAR 16) | X | Printer name |
| IS_DEFAULT | ABAP_BOOLEAN | | Default printer. More than one default for the same warehouse and type is a configuration error. **[Addition, review A4]** |

Maintenance: SM30, generated maintenance dialog. Delivery class C.

## 3.2 ZEXPLBL_WHPL – warehouse to plant mapping **[Addition, review A3]**

LGNUM (key) → WERKS. Used for the factory calendar (T001W-FABKL) and the default plant. If there is no entry, WERKS = LGNUM.

## 3.3 ZEXPLBL_LOG – print request log (FS "Logging and idempotency")

REQUEST_ID (key, UUID), PARENT_REQUEST_ID (set on retry), LABEL_TYPE, PLANT, WAREHOUSE, PRINTER_NAME, TRANSPORT_UNIT, DELIVERY, DELIVERY_ITEM, PRODUCT, LABEL_QTY (override sent), DEFAULT_QTY (calculated), ITEM_SEQUENCE, STATUS (`New`, `Accepted`, `Completed`, `Failed`), CORRELATION_ID (Integration Suite MPL ID), MESSAGE, PAYLOAD (string), plus the admin fields. Delivery class A. Retention and reorganization still need to be defined (review B6).

# 4. CDS and Service

| Entity set | CDS | Notes |
|---|---|---|
| Item | `ZC_EXPLBL_Item` (custom entity) | Query class `ZCL_EXPLBL_ITEM_QUERY`. Filterable on Warehouse, TransportationUnit, Delivery, GoodsIssueDate (ge/le), ShipToCountry, ShipToParty, ShipToName (contains) |
| Printer | `ZC_EXPLBL_Printer` | Filter `Warehouse eq '<plant>'`. The app splits the result by PrintType 01/02 |
| Warehouse | `ZC_EXPLBL_Warehouse` | Warehouse/plant dropdowns |
| Country | `ZC_EXPLBL_Country` | Ship-to country dropdown |
| PrintRequest | `ZC_EXPLBL_PrintRequest` | Log. Static action `submitPrint` (parameter `ZA_EXPLBL_PrintParam`, result `$self`) |
| PrintTypeVH | `ZI_EXPLBL_PrintTypeVH` | Domain fixed values |

Action URL: `POST …/PrintRequest/com.sap.gateway.srvd.zui_explbl.v0001.submitPrint`

Action parameters: LabelType (`USDA_STAMP` or `BILINGUAL_LABEL`), Plant, PrinterName, TransportationUnit, Delivery, DeliveryItem, Material, LabelQuantity, DefaultQuantity, ItemSequence, ParentRequestId.

# 5. Processing Logic (mapping FS → implementation)

## 5.1 Selection (`ZCL_EXPLBL_DATA->SELECT_DOCUMENTS`)

| FS search field | Implementation |
|---|---|
| Warehouse (required) | `/SCDL/DB_PROCI_O-LGNUM = sel` joined to `/SCDL/DB_PROCH_O` → DOCID, DOCNO |
| Delivery | `/SCDL/DB_PROCH_O-DOCNO IN range` |
| Transportation Unit | `/SCWM/TU_DLV` (DOCID, LGNUM) → TU_NUM. With a TU filter, only deliveries assigned to the TUs are kept. Without one, the TU is read for display and an empty TU means "Unassigned". **[Assumption, review A8]** |
| Planned GI From/To | `/SCDL/DB_DATE`: TSTTYPE = EGOODSISSUE, TST_CATEGORY = PLAN, TSTFR between from 00:00:00 and to 23:59:59 (UTC). **[Assumption, review A11]** |
| Ship-To | `/SCDL/DB_BPLOC`: PARTY_ROLE = STPRT, PARTYNO in range (ALPHA conversion), or ADRC-MC_NAME1 CP `*NAME*` |
| Ship-To Country | `/SCDL/DB_BPLOC` → `BUT020` (PARTNER) → `ADRC-COUNTRY`, applied as a post-filter |

Guard (FS §12.8): the warehouse is required, plus a TU, a delivery or a GI range. The UI and the query class both enforce this.

## 5.2 Data retrieval (`ZCL_EXPLBL_DATA->GET_ITEMS`)

1. `/SCWM/CL_DLV_MANAGEMENT_PRD=>GET_INSTANCE( )->QUERY( )` for all DOCIDs in one call: headers (with texts and partners), items (with ref docs) and HU data.
2. `/SCDL/DB_GROUP` for all DOCIDs. Only items with **HIERARCHY_LEVEL = 0** become rows. Batch-split children (child PARENT_OBJECT = parent ITEMID) are merged into their parent.
3. **Certificate Number:** header text type **Z006**, lines concatenated.
4. **Ship-to:** a single join DB_BPLOC → BUT020 → ADRC (party, name, country). No per-row BAPI during search.
5. **Production and expiration dates:** one bulk `MCH1` read (MATNR = PRODUCTNO, CHARG = BATCHNO) for all batches. MIN and MAX of HSDAT and VFDAT across the parent and its batch-split children. **[Assumption, review A7]**
6. **Label QTY (default):** count of HU headers with BOTTOM = X (lowest level) and LETYP ≠ Z001/Z003 that have an HU item for this delivery and product. **[Assumption, review A6]**
7. **Batches:** distinct, sorted batch numbers of the parent and its children.

## 5.3 Print-time data (action `submitPrint`)

| Data | Source |
|---|---|
| Ship-to address (Bilingual) | `BAPI_BUPA_ADDRESS_GETDETAIL` (HOUSE_NO, STREET, STR_SUPPL1, CITY, POSTL_COD1, REGION, COUNTRY) and `BAPI_BUPA_CENTRAL_GETDETAIL` (NAME1, NAME2) for the delivery ship-to partner. **[Assumption, review A9: delivery partner instead of the sales-order SH partner]** |
| Ship-from (Bilingual) | `/SCWM/T300_MD-SCUGUID` → `/SCMB/CL_TMDL_MD_SERVICE->GET_LOCATION` → `GET_ADDRESS_BY_ADRNR`. **BUILDING = establishment number**; if it is blank, Bilingual printing is blocked |
| Minus 1 working day | `DATE_CONVERT_TO_FACTORYDATE` (date − 1, CORRECT_OPTION '-') with the calendar of T001W-FABKL for the mapped plant |

## 5.4 Plant and printer determination (UI)

- The plant defaults from the warehouse in the selection (FS §5) and can be changed. Changing it clears both printer selections and reloads them.
- Printers are read with `Printer?$filter=Warehouse eq '<plant>'` and split into type 01 (USDA) and 02 (Bilingual).
- Preselection: exactly one `IsDefault` entry for a type is preselected. If there are none and only one printer, that printer is preselected. More than one default shows an error message (configuration error). Free-text printer entry is not possible.

## 5.5 Validation (FS §12.6). Run in the UI first, then repeated in the action.

| Check | Message (ZEXPLBL) |
|---|---|
| At least one product row selected, plant and printer selected | UI only |
| Label QTY is a positive whole number | 012 |
| Printer configured for plant and print type | 014 |
| Delivery item exists and the user is authorized | 010 / 004 |
| USDA: Z006 not blank | 015 |
| Production and expiration dates present | 016 |
| Oldest ≤ newest production date; the same for expiration dates | 017 |
| Ship-to country present | 019 |
| Bilingual: plant BUILDING (establishment number) not blank | 018 |

## 5.6 Logging, idempotency and retry

- Each action call gets a new UUID RequestID (FS: "unique RequestID for each submission"). The UI disables both print buttons while requests are running.
- Log status flow:
  - `New`: in the transaction buffer.
  - Then, in the save sequence: `Accepted` or `Completed` (Integration Suite 2xx), or `Failed` (non-2xx, timeout or destination error).
- A retry from the result dialog re-sends **only failed (logged) requests**, with `ParentRequestId` set to the original RequestID. Business-validation errors are not retryable; the user must fix the data first.
- Failures are also written to the application log (object ZEXPLBL, sub-object PRINT, external ID = RequestID).

# 6. Fiori Application

| Area | Implementation (`fiori-app/webapp`) |
|---|---|
| Layout | `sap.f.DynamicPage`, with a collapsible and pinnable header as the filter bar |
| Filters | TU and Delivery: `MultiInput` (multiple values; Enter or scanner adds a token; pasted lists are split). GI date: `DateRangeSelection`. Warehouse (required), Ship-To Country: `Select`. Ship-To: number or name |
| Results | `sap.ui.table.TreeTable`, 3 levels, row highlight on errors. Toolbar: Refresh, Edit Delivery, Expand All, Collapse All, View Settings (sort products), Export (xlsx; needs SAPUI5 `sap.ui.export`) |
| Product row | Material, description, oldest and newest production date, editable Label QTY (value state Error if invalid, Information if overridden), Print checkbox. The header checkbox selects all |
| Footer | Plant, USDA printer and Print USDA Stamps, Bilingual printer and Print Bilingual Labels, message popover button, status text (selected products and total QTY), last refreshed time, user |
| Result dialog | Per product: status, delivery, material, QTY, RequestID, correlation ID, message, JSON payload viewer. "Retry Failed" button |
| Edit Delivery | Exactly one delivery row must be selected. Opens the launchpad intent from `manifest.json › sap.ui5.config.editDeliveryTarget` in a new window, with parameter = delivery number. **[Open, review B3]** |
| Information icon | Help text required by FS §12.15 |
| Code structure | `model/DataService.js` (OData V4 via fetch, CSRF handling), `model/TreeBuilder.js`, `model/Validator.js`, `model/formatter.js`, `controller/App.controller.js`, `view/App.view.xml`, `view/PrintResult.fragment.xml` |

Local development: `npm install && npm start` serves the app with OpenUI5 and a mock of the OData service (`mock/middleware.js`, `mock/data.json`). The mock runs the same validations and simulates a BarTender rejection: printers named `*-02` fail on the first attempt and succeed on retry.

Deployment: build with `ui5 build`, then deploy to the ABAP repository (BSP `ZEXPLBL`) with `@sap/ux-ui5-tooling` (`fiori deploy`). Create a launchpad catalog with the tile and target mapping `ExportLabel-print`, and assign it to the business roles.

# 7. JSON Contract (sent to Integration Suite)

Envelope fields: RequestID, ParentRequestID, TimestampUTC, SourceSystem, UserID, ActionName, LabelType, Plant, Warehouse, PrinterName, TransportationUnit, LabelQuantity, ItemSequence. The action-specific body goes in `usdaLabel` or `bilingualLabel`. **[Pending sign-off, review A5]**

**USDA example**

```json
{
  "RequestID": "43671588-0c7f-4d2e-b8b2-383b17da4c70",
  "ParentRequestID": null,
  "TimestampUTC": "2026-11-28T06:10:08.530Z",
  "SourceSystem": "S4HCLNT100",
  "UserID": "JDIXON",
  "ActionName": "PRINT_USDA_STAMPS",
  "LabelType": "USDA_STAMP",
  "Plant": "1710",
  "Warehouse": "1710",
  "PrinterName": "USDA-PRN-01",
  "TransportationUnit": "TU1000456789",
  "LabelQuantity": 30,
  "ItemSequence": 1,
  "usdaLabel": {
    "outboundDelivery": "8007654321",
    "batches": ["B26100501", "B26102801"],
    "certificateNumber": "MPQ-123456",
    "earliestProductionDate": "2026-10-05",
    "latestProductionDate": "2026-10-28",
    "earliestExpirationDate": "2027-01-03",
    "latestExpirationDate": "2027-01-26",
    "country": "CA"
  }
}
```

**Bilingual example (body only; the envelope is as above with LabelType BILINGUAL_LABEL)**

```json
"bilingualLabel": {
  "shipFromPlantName": "Delphi Processing Plant",
  "shipFromAddress": "4100 Delphi Pike, Delphi, IN 46923, US",
  "establishmentNumber": "EST. 245D",
  "productID": "9075919924113",
  "description": "TRIM_PK_PL,P8X,SPCL,BLND,72%,LEAN,CBQ,CW",
  "earliestProductionDate": "2026-10-05",
  "latestProductionDate": "2026-10-28",
  "earliestProductionDateMinus1WorkingDay": "2026-10-02",
  "latestProductionDateMinus1WorkingDay": "2026-10-27",
  "earliestExpirationDate": "2027-01-03",
  "latestExpirationDate": "2027-01-26",
  "batches": ["B26100501", "B26102801"],
  "shipToName": "Maple Leaf Imports Ltd.",
  "shipToAddress": "220 Bay Street, Suite 1400, Toronto, ON M5J 2W4, CA"
}
```

Dates are ISO 8601 (`YYYY-MM-DD`). Batches are a de-duplicated array sorted in ascending order.

# 8. Integration

| Item | Value |
|---|---|
| Destination | SM59 `ZEXPLBL_CPI`, type G, HTTPS to the iFlow endpoint. Client certificate or OAuth client credentials, per Basis standard |
| Request | `POST`, `Content-Type: application/json`, header `X-Request-ID: <RequestID>` |
| Expected response | HTTP 2xx, body `{"status":"COMPLETED|ACCEPTED|FAILED","message":"…"}`. Header `SAP_MessageProcessingLogID` is stored as the correlation ID |
| iFlow responsibilities | Authenticate, validate the JSON, map to the BarTender Integration Builder contract (template chosen by LabelType and, if required, by country/language), route to the BarTender server for the printer, return the acknowledgement |
| Timeout / failure | Logged as `Failed`, with the message shown in the result dialog and available for controlled retry |

# 9. Security

- Authorization object **ZEXPLBL_PR**:
  - `ACTVT` 03 (display) or 16 (execute/print)
  - `/SCWM/LGNU` (warehouse)
  - `ZEXPLBL_PT` (print type)
- Checks:
  - Search: ACTVT 03 for the warehouse, in the query class.
  - Print: global ACTVT 16, then per request ACTVT 16 for the plant and print type, in the behavior pool.
- Display authorization does not imply print authorization (FS §7). Z006 changes are authorized in Maintain Outbound Delivery Orders (standard).
- Launchpad: a business catalog with the tile and target mapping, assigned through business roles. Role names and approvers are still open (review B4).

# 10. Error Handling and Messages

- Business validation errors are shown inline (row highlight, QTY value state) and in the message popover. No request is sent.
- Backend business errors come back as an OData error with the ZEXPLBL message, shown per product in the result dialog.
- Integration Suite or BarTender failures: the log row is `Failed`, the RequestID and correlation ID are displayed, controlled retry is offered, and technical details go to the application log.
- Message class texts: see `abap/README.md`.

# 11. Performance (FS §12.8: 500 product rows in 5 seconds)

- All reads are set-based per DOCID list: one delivery query, plus one SELECT each on DB_GROUP, DB_BPLOC/BUT020/ADRC, DB_DATE and MCH1.
- No BAPI or text API per row during search. The BAPIs run only at print time for the selected rows.
- The TreeTable renders only visible rows. The client keeps at most 5,000 rows (`$top=5000`).
- Print requests run sequentially per product, which is predictable for BarTender ordering and gives a clear per-row result. For large batches, `$batch` change sets could be used.

# 12. Unit Test Mapping (FS §13)

| FS ID | How covered |
|---|---|
| 01 | e2e: search by GI range for warehouse 1710 → 2 TUs, 5 deliveries, 8 products, unassigned group last |
| 02 | **Out of app scope** (jump-out). Tested in Maintain Outbound Delivery Orders, then Refresh (review A1) |
| 03 | e2e and unit test: USDA blocked for delivery 8007654401 (no Z006) with a delivery-specific message |
| 04 | Backend: HU count and batch merge. Test in Q with a multi-HU, multi-batch delivery |
| 05 | UI: QTY override (Information state), sent as LabelQuantity and logged with DefaultQuantity |
| 06 | e2e: USDA request JSON checked (keys and values) |
| 07 | API test: Bilingual JSON incl. establishment number, minus-1 dates, ship-to |
| 08 | Unit test: minus 1 working day across a weekend and a plant holiday |
| 09 | API test: plant 1720 (blank BUILDING) → error EXPLBL/018 |
| 10 | e2e: delivery 8007654402 without dates → blocked, row highlighted |
| 11 | e2e: printer `*-02` → Failed with RequestID; Retry Failed → Completed with ParentRequestID |
| 12 | Backend: ZEXPLBL_PR checks. Test with roles lacking 03 or 16 |
| 13 | e2e: plant 1710 → 1720 clears and reloads printers (USDA-DAL-01 / BL-DAL-01) |
| 14 | Q-system volume test with 500 product rows (ST05 / SAT: no per-row SQL) |

Automated tests in the repository: `fiori-app/test/unit.test.js` (`npm test`). The e2e flows above were run against the mock with Playwright and headless Chromium.

# 13. Build Verification Items

The ABAP sources were written without access to an SAP system and must be activated and checked on the target release. Release-specific API signatures are marked `VERIFY` in the code and listed in `abap/README.md`. The main ones:
- the include-data flags and HU output of `/SCWM/CL_DLV_MANAGEMENT_PRD->QUERY`
- the header-text structure for Z006
- `/SCMB/CL_TMDL_MD_SERVICE` method signatures
- the time zone for the planned GI timestamp

# 14. Open Items

See *RA-094_FS_Review.md*, especially:
- A1 (Z006 maintenance)
- A3 (plant vs warehouse)
- A4 (printer table)
- A5 (JSON contract)
- B1 (label-number table, not built)
- B2 (Bilingual language and template)
- B3 (Edit Delivery intent)
- B4 (security roles)
