# ZOTCR_SALES_MARGIN_REPORT: RA_045 Darden test findings and fixes

The fixes below come from the tester's comments in `RA_045 Darden Report_test.xlsx`.
Only the main program is in this repo. The `_TOP`, `_S01` and `_F01` includes are not, so
the snippets use **assumed names** (`s_audat`, `s_lfdat`, `gt_output`, ...). Rename them to match your includes.

| # | Section | Tester comment | Where the fix goes |
|---|---------|----------------|--------------------|
| 1 | Selection criteria | Filter by **Document date** doesn't work: VBAK has 3 records, report shows 2394 | `_F01` `get_data` |
| 2 | Header | Replace "Report: XXXX Records" with **"The Darden Report"** | `_F01` `display_alv` |
| 3 | Layout | **Customer Hierarchy Cust Number & Name** (VBPA-KUNNR for PARVW 1A–1D, KNA1-NAME1); partner filter returns 0 rows, ~173 expected | `_TOP`, `_F01` |
| 4 | Layout | **Clean previous criteria**: after Back, the old values are still on the screen | main program (**done**) and `_S01` |
| 5 | Selection criteria | Filter by **Delivery date** doesn't work | `_F01` `get_data` |
| 6 | Item details | **Currency** missing in item details (e.g. SO 30000366) | `_TOP`, `_F01` |

---

## 1. Document date filter is ignored

**Symptom:** For Document Date = 09/22/2026, SE16N on VBAK finds 3 orders (30000202/203/204), but the report shows 2394 rows. That is every order for sales org 1710 / channel 10 / division 00.

**Cause:** The date select-option never reaches the `WHERE` clause. One of these is happening:
- it is missing from the clause;
- it is applied to the wrong field (`ERDAT` "Created On" instead of `AUDAT` "Document Date");
- it is only applied in a second select whose result is never used to filter the main table.

**Fix (`get_data`):**
```abap
SELECT vbak~vbeln, vbak~audat, vbak~erdat, vbak~waerk, vbak~kunnr, ...
  FROM vbak
  INNER JOIN vbap ON vbap~vbeln = vbak~vbeln
  WHERE vbak~vkorg IN @s_vkorg
    AND vbak~vtweg IN @s_vtweg
    AND vbak~spart IN @s_spart
    AND vbak~vbeln IN @s_vbeln
    AND vbak~auart IN @s_auart
    AND vbak~kunnr IN @s_kunnr
    AND vbak~audat IN @s_audat      " <-- Document Date (was missing / wrong field)
    AND vbak~erdat IN @s_erdat      " Created On
    AND vbak~ernam IN @s_ernam      " Created By
    AND vbak~bstnk IN @s_bstnk      " Customer Reference
  INTO TABLE @gt_output.
```
> The ALV shows **one row per item**, so after the fix the row count is the number of items in those 3 orders, not 3. Tell the tester this, or show the header count in the title.

## 2. Title: "The Darden Report"

Remove the dynamic `Report : &1 Records` text and use a fixed title. Create text symbol `T01` = `The Darden Report`.

```abap
" SALV (CL_SALV_TABLE)
go_alv->get_display_settings( )->set_list_header( CONV #( 'The Darden Report'(t01) ) ).

" or REUSE_ALV_GRID_DISPLAY / CL_GUI_ALV_GRID
ls_layout-grid_title = 'The Darden Report'(t01).
```

## 3. Customer Hierarchy Cust Number & Name

**Expected:** For SO 30000009 the sold-to is 2001512, but the hierarchy column must show partner **6000000**. That value is `VBPA-KUNNR` where `PARVW` is 1A, 1B, 1C or 1D, and the name comes from `KNA1-NAME1`.
The column currently repeats the sold-to number (2001829). Filtering by partner function 1A–1D returns 0 rows instead of about 173.

**Cause:** Hierarchy partners are stored at **header level** (`VBPA-POSNR = '000000'`). Two likely causes:
- the select joins VBPA on the item number (`vbpa~posnr = vbap~posnr`), so it never matches;
- the select reads `PARVW = 'AG'` (sold-to) instead of 1A–1D.

**Fix:**
```abap
" _TOP: output structure
  hier_kunnr TYPE vbpa-kunnr,   " Customer Hierarchy Cust Number
  hier_name  TYPE kna1-name1,   " Customer Hierarchy Cust Name

" _F01 get_data, after the main select
IF gt_output IS NOT INITIAL.
  SELECT vbpa~vbeln, vbpa~parvw, vbpa~kunnr, kna1~name1
    FROM vbpa
    INNER JOIN kna1 ON kna1~kunnr = vbpa~kunnr
    FOR ALL ENTRIES IN @gt_output
    WHERE vbpa~vbeln = @gt_output-vbeln
      AND vbpa~posnr = '000000'                     " header partners only
      AND vbpa~parvw IN ('1A','1B','1C','1D')
    INTO TABLE @DATA(lt_hier).
  SORT lt_hier BY vbeln parvw.                       " 1A first (top node)

  LOOP AT gt_output ASSIGNING FIELD-SYMBOL(<ls_out>).
    READ TABLE lt_hier INTO DATA(ls_hier)
         WITH KEY vbeln = <ls_out>-vbeln BINARY SEARCH.
    IF sy-subrc = 0.
      <ls_out>-hier_kunnr = ls_hier-kunnr.
      <ls_out>-hier_name  = ls_hier-name1.
    ENDIF.
  ENDLOOP.
ENDIF.

" Partner-function selection on the screen: filter at header level as well
"   ... AND EXISTS ( SELECT vbeln FROM vbpa
"                     WHERE vbeln = vbak~vbeln AND posnr = '000000'
"                       AND parvw IN @s_parvw AND kunnr IN @s_hkunnr )
```
Field catalog: add `HIER_KUNNR` with heading "Customer Hierarchy Cust Number" and `HIER_NAME` with heading "Customer Hierarchy Cust Name".
**Ask the functional team:** if one order has several hierarchy levels, which one should the column show? The code takes 1A, the top node.

## 4. Clean the previous criteria (fixed in the main program)

**Cause:** Sales Org 1710 / Channel 10 / Division 00 and Delivery 80000085 come back after `LEAVE TO TRANSACTION` because the select-options have `MEMORY ID` (VKO, VTW, SPA, VL ...). They are refilled from SAP memory or the user's SU3 parameters every time the screen opens.

**Fix:**
- **Main program (done):** On the first display, `AT SELECTION-SCREEN OUTPUT` clears every select-option generically (`PERFORM clear_select_options`). This happens after SPA/GPA has filled the fields. `LEAVE TO TRANSACTION` now runs only when `sy-tcode = 'ZOTCR_SALES_MARGIN'`, so SE38 test runs don't break.
- **`_S01` (recommended):** remove `MEMORY ID xxx` from the `SELECT-OPTIONS`. Do not use `SET PARAMETER ... SPACE` to clear them, because that wipes the values in VA03, VL03N and other transactions too.
- If org data should still be pre-filled, deliver a transaction variant instead of relying on memory IDs.

## 5. Delivery date filter is ignored

**Cause:** The delivery header fields (Delivery Document, Type, Date, Shipping Conditions, Route) are read from LIKP after the main select, or not at all. Their result never removes orders from `gt_output`.

**Fix (`get_data`, before or after the main select):**
```abap
IF s_vbelnd[] IS NOT INITIAL OR s_lfart[] IS NOT INITIAL OR s_lfdat[] IS NOT INITIAL
   OR s_vsbed[] IS NOT INITIAL OR s_route[] IS NOT INITIAL.

  SELECT DISTINCT lips~vgbel AS vbeln
    FROM likp
    INNER JOIN lips ON lips~vbeln = likp~vbeln
    WHERE likp~vbeln IN @s_vbelnd      " Delivery Document
      AND likp~lfart IN @s_lfart       " Delivery Type
      AND likp~lfdat IN @s_lfdat       " Delivery Date
      AND likp~vsbed IN @s_vsbed       " Shipping Conditions
      AND likp~route IN @s_route       " Route
    INTO TABLE @DATA(lt_so_from_dlv).

  " keep only orders that have a matching delivery
  DATA(lr_vbeln) = VALUE rseloption( FOR ls IN lt_so_from_dlv
                                     ( sign = 'I' option = 'EQ' low = ls-vbeln ) ).
  IF lr_vbeln IS INITIAL.
    CLEAR gt_output.            " nothing matches -> empty report
  ELSE.
    DELETE gt_output WHERE vbeln NOT IN lr_vbeln.
  ENDIF.
ENDIF.
```
(For large volumes, push this into the main select as `AND EXISTS ( SELECT ... FROM lips INNER JOIN likp ... WHERE lips~vgbel = vbak~vbeln ... )`. That avoids a huge range table.)

## 6. Currency missing in item details

**Cause:** The net value column has no currency key. The structure or field catalog has no `WAERK`, or the amount column is not linked to one.

**Fix:**
```abap
" _TOP: output structure
  waerk TYPE vbap-waerk,

" _F01 select: add vbap~waerk (fallback vbak~waerk) to the field list

" SALV
DATA(lo_cols) = go_alv->get_columns( ).
lo_cols->get_column( 'NETWR' )->set_currency_column( 'WAERK' ).  " repeat for each amount column (cost, margin, ...)

" Field catalog (REUSE / CL_GUI_ALV_GRID)
ls_fcat-fieldname = 'NETWR'. ls_fcat-cfieldname = 'WAERK'.
```
Re-test with SO 30000366 and check that USD appears in the item rows.

---

### Re-test checklist
1. Document Date 09/22/2026 returns only the items of 30000202, 30000203 and 30000204.
2. The title reads "The Darden Report".
3. SO 30000009 shows hierarchy customer 6000000 with its name. Partner filter 1A–1D returns about 173 orders.
4. Back from the ALV shows an empty selection screen.
5. A Delivery Date or Delivery 80000085 filter returns only the linked orders.
6. The currency column is filled for SO 30000366.

---

## CDS view `ZOTCI_SalesMerginReport`: problems found

The corrected view is in `zotci_salesmerginreport.ddls.asddls`.

| Problem in the current view | Effect | Fix |
|---|---|---|
| `_SoPartner_SH` filters `PartnerFunction = 'WE' AND = 'SP' AND = 'ZC' AND = 'ZR'` | That condition can never be true, so Ship-to, Ship-to country and Carrier are always empty | One `[0..1]` association per partner function, using the internal codes: `WE` = ship-to, `SP` = forwarding agent |
| No `SalesDocumentDate` (VBAK-AUDAT) or `PurchaseOrderByCustomer` (BSTNK) | **#1**: the "Document Date" filter has no field to work on. Only `CreationDate` (ERDAT) exists | Added both fields. In ABAP, map `s_audat` to `SODocumentDate` |
| No hierarchy partners | **#3** | `_Hier1A` .. `_Hier1D` associations (header-level VBPA). `CustHierarchyCustomer` and `CustHierarchyCustomerName` are built with `coalesce` |
| `OpenQuantityIndicator` = `OrderQuantityUnit` | The column shows "CS" instead of an indicator | Removed. Compute it in ABAP: order qty minus delivered qty greater than 0 gives 'X' |
| Weights annotated with `OrderQuantityUnit` | Wrong unit reference | `ItemWeightUnit` |
| `[0..*]` cardinality on associations that return at most one row | Misleading; a real `[0..*]` path in the projection multiplies rows | `[0..1]` |
| `TransactionCurrency` is in the view, but the ALV currency column is empty | **#6**: in ABAP the output field (e.g. `WAERK`) is never filled. `MOVE-CORRESPONDING` skips it because the names differ | `ls_out-waerk = ls_cds-transactioncurrency`, or name the ALV field `TRANSACTIONCURRENCY`, and link the amount columns to it (see #6) |

ABAP select for #1, against the CDS:
```abap
SELECT * FROM zotci_salesmerginreport
  WHERE salesorganization   IN @s_vkorg
    AND distributionchannel IN @s_vtweg
    AND organizationdivision IN @s_spart
    AND sodocumentdate      IN @s_audat      " Document Date
    AND socreatedon         IN @s_erdat      " Created On
    AND customerreference   IN @s_bstnk
  INTO TABLE @DATA(lt_cds).
```

## 9. Items appear duplicated (SO 30000484: 4 rows, VBAP has 1 item)

**What the screenshots show:** SO 30000484 has one item (10). Its delivery 80000556 has a **batch split**: main item `000010` plus sub-item `900010` (batch 6327010010).
The report rows are:

| Del. item | Batch |
|---|---|
| 900010 | 6327010010 |
| 10 | 6327010010 |
| 900010 | (blank) |
| 10 | (blank) |

That is 2 delivery lines × 2 batch lines, a cross product.

**Cause** (the delivery join is in ABAP, because `_Delivery` is commented out in the CDS):
1. LIPS is joined on `VGBEL`/`VGPOS` only, so both the main item and the batch-split sub-item match the SO item.
2. The batch, Mfg. date and gross weight are read by delivery + material, or by delivery only, instead of by delivery **item**. Every delivery line then picks up every batch line.

**Fix:** one row per SO item and delivery item. Use the main delivery item for quantities and status, and take the batch from its sub-item.
```abap
" delivery main items only (UECHA = 0 -> not a batch-split sub-item)
SELECT lips~vgbel, lips~vgpos, lips~vbeln, lips~posnr, lips~lfimg, lips~vrkme,
       lips~charg, likp~lfart, likp~lfdat, likp~vstel, likp~btgew, likp~gewei
  FROM lips
  INNER JOIN likp ON likp~vbeln = lips~vbeln
  FOR ALL ENTRIES IN @lt_cds
  WHERE lips~vgbel = @lt_cds-salesdocument
    AND lips~vgpos = @lt_cds-salesdocumentitem
    AND lips~uecha = '000000'
  INTO TABLE @DATA(lt_dlv).

" batch of batch-split sub-items, keyed by delivery + MAIN item
IF lt_dlv IS NOT INITIAL.
  SELECT vbeln, uecha AS posnr, charg
    FROM lips
    FOR ALL ENTRIES IN @lt_dlv
    WHERE vbeln = @lt_dlv-vbeln
      AND uecha = @lt_dlv-posnr
    INTO TABLE @DATA(lt_batch).
  SORT lt_batch BY vbeln posnr.
ENDIF.
" READ lt_batch WITH KEY vbeln/posnr BINARY SEARCH -> fill CHARG when the main item has none.
" Mfg. date: MCH1/MCHA by MATNR + CHARG (+ WERKS), i.e. by the batch, not by delivery.
```
If one item has **several** batches, decide with the functional team: either show the first batch, or show one row per sub-item and drop the main item.

## 10. Typo: column "material" should be "Material"

This is the delivery-section column in the field catalog:
```abap
ls_fcat-seltext_l = ls_fcat-seltext_m = ls_fcat-seltext_s = ls_fcat-reptext_ddic = 'Material'.
" SALV: lo_col->set_long_text( 'Material' ). set_medium_text( ... ). set_short_text( ... ).
```
Better still, leave the texts empty and let them come from the data element (MATNR).

### Re-test checklist (additions)
7. Ship-to, Ship-to country and Carrier columns are filled.
8. SO 30000484 shows 1 row (item 10, delivery 80000556 / 10, batch 6327010010).
9. The column header reads "Material".

---

## Consumption view `ZOTCC_SALESMERGINREPORT`

The corrected view is in `zotcc_salesmerginreport.ddls.asddls`.

| Problem | Effect | Fix |
|---|---|---|
| `_Delivery` is `[0..*]` with no filter | Every `_Delivery.*` field joins **all** delivery rows of the SO item, batch-split sub-items (900001+) included. This is one doubling in **#9** | Path filter `_Delivery[ HigherLvlItmOfBatSpltItm = '000000' ]`. `ZOTCI_DeliveryMarginReport` must expose `HigherLvlItmOfBatSpltItm` (LIPS-UECHA, from `I_DeliveryDocumentItem`) |
| `_billing` is `[1..1]` | Wrong for unbilled items. If the billing view returns invoice + cancellation, or one invoice per partial delivery, rows multiply | `[0..1]`. `ZOTCI_BILLINGMARGINREPORT` must exclude cancelled and cancellation documents (`BillingDocumentIsCancelled = ''`, `CancelledBillingDocument = ''`). With partial deliveries, join billing on **delivery** document/item (VBRP-VGBEL/VGPOS), not the SO item, or deliveries × invoices cross-multiply |
| Item weights reference `OrderQuantityUnit` | Wrong unit | `SOItemWeightUnit`. It is renamed because `ItemWeightUnit` is already used by the delivery fields |
| `PartnerFunction`, `CustomeRPartherFunction`, `Carrier_SH(_Name)`, `OpenQuantityIndicator` | Always empty, or the wrong value | Removed. Replaced by `Carrier_SP/ZC/ZR(_Name)` and `CustHierarchyCustomer(Name)`. **Search the `_TOP`/`_F01` includes for these names** and update the structure and field catalog. Compute the open-quantity flag in ABAP |
| `shipToParty  /* sold to party */` | Misleading comment | It is the ship-to (WE) |
| Label `sales Merinereport` | Typo | `Sales Margin Report` |

**Still needed for #9:** the screenshot shows delivery item 10 **and** sub-item 900010, each once with batch 6327010010 and once without. The path filter removes the sub-item rows. The batch/blank doubling, though, comes from **inside `ZOTCI_DeliveryMarginReport`**: Batch or ManufactureDate is joined by delivery or material rather than by delivery item. Send that view and I can fix it. The batch should come from the sub-item, `LIPS-UECHA = main POSNR`, read through an association to the sub-item and `MCH1` for the manufacture date.

**ABAP side** (`get_data` on the consumption view):
```abap
SELECT * FROM zotcc_salesmerginreport
  WHERE salesorganization    IN @s_vkorg
    AND distributionchannel  IN @s_vtweg
    AND organizationdivision IN @s_spart
    AND sodocumentdate       IN @s_audat     " #1 Document Date
    AND deliverydocument     IN @s_vbelnd    " #5
    AND deliverydocumenttype IN @s_lfart
    AND deliverydate         IN @s_lfdat     " #5 Delivery Date
  INTO TABLE @DATA(lt_data).
" If any delivery select-option is filled, also: AND deliverydocument <> ''
```
