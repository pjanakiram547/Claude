# ZTM_FO_CREATE_CARR_INVOICE_TST: performance rework

Ticket: 90133 TM1 - Top 10 background jobs.
Source: `ztm_fo_create_carr_invoice_tst.prog.abap`. It still uses include `ZTM_FO_CREATE_CARR_INVOICE_F01` (forms `APP_LOG_CREATE`, `APP_LOG_ADD_MSG`, `APP_LOG_SAVE`), which is unchanged.
**Not compiled**: no SAP system was available. Run a syntax check and the tests below before transport.

## ECC / classic syntax

The program uses only classic ABAP so it compiles on older NetWeaver releases (7.0x and up):
- no inline declarations (`DATA(...)`, `FIELD-SYMBOL(...)`), no `VALUE`, `CONV`, `REDUCE` or `NEW`
- no table expressions (`itab[ ... ]`) or `line_exists`, and no secondary table keys
- no string templates: `CONCATENATE`, plus `CONVERSION_EXIT_ALPHA_INPUT` instead of `ALPHA = IN`
- classic Open SQL: no `@` host variables and no comma-separated field lists
- `CALL METHOD` / `CREATE OBJECT` throughout

Note that the `/SCMTMS/` and `/BOBF/` objects exist only on an SAP TM system, so the program runs there, not on a plain ECC system.

Two declarations to check in SE24 (marked `VERIFY` in the source):
- `tt_carrier_invoice_alv` must match the type of `ET_ZTM_CARRIER_INVOICE_ALV` of `ZCL_TM_EDI_INV_CREAT_EMAIL->CREATE_CARRIER_INVOICE_NEW3`. If that parameter uses a DDIC table type, use that type instead.
- The doc-flow object is held as `REF TO object` and `GET_DOC_FLOW` is called dynamically, so its class does not need to be named.

## Bugs fixed

| # | Where | Problem | Fix |
|---|-------|---------|-----|
| 1 | All three 90133 `UPDATE ztm_carr_invoice FROM TABLE @lt_db_update` | Rows held only the key plus STATUS / MESSAGE / CHANGED*. `UPDATE FROM TABLE` writes **every** column, so CARRIER, PO, BOL, amounts, FILENAME and the rest were overwritten with initial values. | `lcl_db` keeps the full DB image of every selected row and builds update rows from it. Only the intended fields change. |
| 2 | Multiple FOs for PO/BOL (`V_CNT`) | `V_CNT` was not reset after an error. After the first "Multiple FOs found for PO/BOL" error, every later multi-FO invoice failed `CHECK V_CNT < 2` and was skipped with no status update. The errored invoice was also added to the e-mail list once per extra FO. | `V_CNT` is reset per invoice, and the error is recorded once. |

## Performance changes

| Area | Before | After |
|------|--------|-------|
| DB updates | `UPDATE ... SET ... WHERE` per row in 4 loops | One `UPDATE ... FROM TABLE` per stage |
| Duplicate-invoice check | `SELECT *` (all columns) with a duplicate FAE driver | 3 columns, distinct driver |
| Carrier/PO and Carrier/FO duplicates | Nested `LOOP ... WHERE` on standard tables, O(n²) | Sort once, single pass with group change |
| Multiple FOs per PO | `MODIFY ... WHERE` inside `AT END OF`, O(n²) | Hashed count table |
| PO/BOL FO count | Full-table `LOOP ... WHERE` per invoice | `BINARY SEARCH` plus a bounded scan |
| DTR, partner, party, execution, open-invoice lookups | `READ TABLE` without key (linear) | Sorted / hashed keys or `BINARY SEARCH` |
| Per-invoice charge loop | `LOOP AT lt_data WHERE` and `LOOP AT lt_d_tordrf WHERE` per invoice | Sorted copies keyed by TOR_ID / PARTNER |
| FO execution status | All TORROT rows for the FOs | Only `EXECUTION = '03'`, TOR_ID only |
| FAE drivers | Duplicates sent to the DB | De-duplicated (PO, parent key, TRQ ID, SFIR ID, source key, qRFC queue) |
| Constants | 6 loops over the same table | One loop with `CASE` |
| Record limit `S_RECPRO` | Copy the table and re-append row by row | `DELETE ... FROM n + 1` |

## Removed (no effect on results)

- Two `/SCMTMS/D_TORDRF` SELECTs (BTD types 001 and 58) whose result was never read.
- `LT_FO_ID1` and `LT_ALL_CAHRGE` build loops (never read).
- The relation × doc-flow triple loop that built `LT_TOR_KEY_VALID`. It always ended equal to `LT_TOR_KEY`, because all invoice FO keys were added to it afterwards. `GET_DOC_FLOW` is still called, since its relations drive the ZCIV SELECT.
- About 1,000 lines after `CHECK 1 = 2.`: charge sum-up, per-charge `MODIFY`, the second `CREATE_CARRIER_INVOICE_NEW3` and ALV. That code could never run.

## Kept as is (worth a separate look)

- One `ZTM_ADD_CHARGES_TO_FO_QRF` call plus one `CREATE_CARRIER_INVOICE_NEW3` call per invoice. This is now the main runtime cost. Batching them means changing the FM and the class.
- The qRFC wait checks `QRFCDATUM` and `QRFCUZEIT` with separate `BETWEEN`s, so a run that crosses midnight finds no queues.
- `RETURN` after the EDI-R step skips `APP_LOG_SAVE` when every invoice was EDI-R.
- An empty `TOR_TYPE_OLD` constant range still matches every FO (`IN` on an empty range), as before.

## Assumptions to verify

- `ZUNIQKEY` + `ZUINQKEY_ITEM` is the primary key of `ZTM_CARR_INVOICE`. The original 90133 code already assumed this.
- `ZTM_TT_TORDRF` has the same line layout as the original inline SELECT. `ty_tordrf` keeps the same component order and types.

## Test checklist (compare old and new report on a copy of the same data)

1. Duplicate CARRIER invoice → ERROR "Duplicate Carrier Invoice", **all other columns unchanged** (bug 1).
2. Two invoices for one Carrier/PO → the newest is processed, the older gets ERROR.
3. Pre-TM FO type → EDI-R with TOR_ID set.
4. No DTR ZID1 → PARKED. No FO → ERROR.
5. Two multi-FO invoices with the same PO/BOL followed by a valid multi-FO invoice → the valid one is processed (bug 2).
6. Carrier/FO duplicates, and an open carrier invoice for the FO → ERROR.
7. Happy path: FO set to In Execution, BP added, charges added, carrier invoice created, SLG1 log saved.
8. Runtime: compare SAT / ST05 for the same selection.
