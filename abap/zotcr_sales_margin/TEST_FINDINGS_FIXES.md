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
