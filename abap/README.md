# RA-094 ABAP backend (S/4HANA EWM, RAP / OData V4)

Source for the backend of the **EWM USDA Stamp and Bilingual Label Printing** Fiori app.
Files are plain ABAP/CDS source in ADT naming (`*.clas.abap`, `*.ddls.asddls`, …), ready to paste into ADT.
They are **not** an abapGit repository (no XML metadata), and they were **not compiled**: no SAP system was available when they were written.
Lines marked `VERIFY` use release-specific EWM signatures. Check those in SE24/SE37 on the target release first; the list is at the end of this file.

## Objects

| # | Object | Type | Purpose |
|---|--------|------|---------|
| 1 | `ZEXPLBL` | Package | All objects below |
| 2 | `ZEXPLBL_PTYPE` | Domain / data element, CHAR 2 | Print type. Fixed values `01` USDA Stamp, `02` Multilingual (Bilingual) Label |
| 3 | `ZEXPLBL_PRNTN` | Domain / data element, CHAR 16 | Printer name |
| 4 | `ZEXPLBL_PRN` | Table (`zexplbl_prn.tabl.ddl`) | Printers per warehouse/plant and print type, plus a default flag. Maintained in SM30 (generate a table maintenance dialog) |
| 5 | `ZEXPLBL_WHPL` | Table | Warehouse → plant mapping (default plant, factory calendar via T001W-FABKL). Maintained in SM30 |
| 6 | `ZEXPLBL_LOG` | Table | Print request log (RequestID, status, correlation ID, payload) |
| 7 | `ZI_EXPLBL_PrintTypeVH` | CDS view | Value help for print type (domain fixed values) |
| 8 | `ZC_EXPLBL_Printer` | CDS view | Printers exposed to the app |
| 9 | `ZC_EXPLBL_Warehouse` | CDS view | Warehouse/plant value help (/SCWM/T300 + texts + mapping) |
| 10 | `ZC_EXPLBL_Country` | CDS view | Ship-to country value help |
| 11 | `ZC_EXPLBL_Item` | CDS custom entity | Product rows (TU / delivery / product), served by the query class |
| 12 | `ZA_EXPLBL_PrintParam` | CDS abstract entity | Parameter of action `submitPrint` |
| 13 | `ZR_EXPLBL_PrintRequest` / `ZC_EXPLBL_PrintRequest` | Root view + projection | Print request log business object |
| 14 | `ZR_EXPLBL_PrintRequest` / `ZC_EXPLBL_PrintRequest` | Behavior definitions | Managed BO, unmanaged save, static action `submitPrint` |
| 15 | `ZUI_EXPLBL` | Service definition | Exposes Item, Printer, Warehouse, Country, PrintRequest, PrintTypeVH |
| 16 | `ZUI_EXPLBL_O4` | Service binding, OData V4 – UI | URL `/sap/opu/odata4/sap/zui_explbl_o4/srvd/sap/zui_explbl/0001/` (create in ADT; must match the app's `manifest.json`) |
| 17 | `ZCL_EXPLBL_DATA` | Class | Selection and data retrieval per FS 12.4 |
| 18 | `ZCL_EXPLBL_ITEM_QUERY` | Class | `IF_RAP_QUERY_PROVIDER` for `ZC_EXPLBL_Item` |
| 19 | `ZCL_EXPLBL_PAYLOAD` | Class | JSON builder (envelope + USDA or Bilingual body) |
| 20 | `ZCL_EXPLBL_CPI_CLIENT` | Class | HTTP POST to Integration Suite through destination `ZEXPLBL_CPI` |
| 21 | `ZBP_R_EXPLBL_PrintRequest` | Behavior pool | Authorization, validations, action, save (Integration Suite call + log) |
| 22 | `ZCX_EXPLBL` | Exception class | Technical errors |
| 23 | `ZEXPLBL` | Message class | Texts below |
| 24 | `ZEXPLBL_PR` | Authorization object | See below |
| 25 | `ZEXPLBL` / `PRINT` | Application log object / sub-object (SLG0) | Technical details of failed requests |
| 26 | `ZEXPLBL_CPI` | RFC destination, type G (SM59) | Integration Suite iFlow endpoint and authentication (client certificate or OAuth). Not transported |

## Creation order

1. Domains and data elements (2, 3), then tables (4–6). Generate the SM30 maintenance dialogs for `ZEXPLBL_PRN` and `ZEXPLBL_WHPL`.
2. Message class (23), exception class (22), authorization object (24) and application-log object (25).
3. CDS views 7–10 and 12–13, then classes 17, 19 and 20.
4. Custom entity 11, then query class 18 (they reference each other; activate together).
5. Behavior definitions 14, then behavior pool 21 (generate the skeleton with the ADT quick fix, then paste the local types).
6. Service definition 15, then service binding 16. Publish the binding locally (`/IWFND/V4_ADMIN` on a hub system).
7. SM59 destination `ZEXPLBL_CPI`, then the Fiori app deployment and launchpad content (see `../fiori-app/README.md`).

## Message class ZEXPLBL

| No | Text |
|----|------|
| 001 | Error reading outbound delivery data |
| 002 | Error reading ship-from address of the warehouse |
| 003 | No factory calendar found for warehouse/plant &1 |
| 004 | No authorization to print for plant &1 |
| 010 | Delivery &1 item &2 not found or not authorized |
| 011 | Unknown label type &1 |
| 012 | Label QTY for material &1 must be a positive whole number |
| 014 | Printer &1 is not configured for plant &2 and this label type |
| 015 | Delivery &1: Certificate Number (Z006) is missing. Maintain it via Edit Delivery |
| 016 | Delivery &1, material &2: production/expiration dates are missing |
| 017 | Delivery &1, material &2: date range is inconsistent |
| 018 | Plant &1: establishment number (address field BUILDING) is blank; Bilingual printing blocked |
| 019 | Delivery &1: ship-to country is missing |

## Authorization object ZEXPLBL_PR

| Field | Values | Meaning |
|-------|--------|---------|
| `ACTVT` | `03` Display, `16` Execute | `03` is checked at search, `16` at print |
| `/SCWM/LGNU` | Warehouse number | Search warehouse / selected plant |
| `ZEXPLBL_PT` | `01`, `02` | Print type (USDA / Bilingual) |

As FS section 7 requires, display access does not grant print access. Suggested roles:
- **Display:** `ACTVT 03`.
- **Printer:** adds `ACTVT 16` with the allowed print types.

Changing Z006 is authorized in the Maintain Outbound Delivery Orders app, not here.

## Integration Suite contract (expected by `ZCL_EXPLBL_CPI_CLIENT`)

- **Request:** `POST` of the JSON body produced by `ZCL_EXPLBL_PAYLOAD`. The `X-Request-ID` header carries the RequestID.
- **Response:** HTTP 2xx with `{ "status": "COMPLETED" | "ACCEPTED" | "FAILED", "message": "..." }`. Integration Suite sets the `SAP_MessageProcessingLogID` header, which is stored as the correlation ID.
- **Non-2xx or connection error:** the log row gets status `Failed`, and the app offers a controlled retry. A retry is a new request whose `ParentRequestID` is the original RequestID.

## VERIFY list (release-specific, confirm before activation)

| Where | What to confirm |
|-------|-----------------|
| `ZCL_EXPLBL_DATA->GET_ITEMS` | The `/SCWM/CL_DLV_MANAGEMENT_PRD->QUERY` include-data flags and HU export parameters (`ET_HU_HEADERS`, `ET_HU_ITEMS`) that the FS names. If the release returns no HU data there, read HUs with `/SCWM/CL_WM_PACKING` or `/SCWM/HU_READ_MULT` for the delivery's HUs |
| `ZCL_EXPLBL_DATA->GET_ITEMS` | Structure of header texts (`TEXT` / `TEXT_LINES` / `TDLINE`) for text type Z006 |
| `ZCL_EXPLBL_DATA->GET_ITEMS` | HU header flag `BOTTOM` (lowest-level HU) and HU item fields `QDOCID` / `MATID` |
| `ZCL_EXPLBL_DATA->SELECT_DOCUMENTS` | Time zone used to compare the planned GI timestamp (`TSTFR`) with the date range (UTC is assumed) |
| `ZCL_EXPLBL_DATA->GET_SHIP_FROM_ADDRESS` | Method names and parameters of `/SCMB/CL_TMDL_MD_SERVICE` (`GET_LOCATION`, `GET_ADDRESS_BY_ADRNR`) |
| `ZC_EXPLBL_Item` | Lengths of TU number (`/SCWM/TU_DLV-TU_NUM`) and EWM `DOCNO` (35) |
