*&---------------------------------------------------------------------*
*& Report ZOTCR_SALES_MARGIN_REPORT
*&---------------------------------------------------------------------*
*& Master Standard Sales Margin Report ("The Darden Report")
*&
*& Test round RA_045 fixes in this main program:
*&   #4 "Clean the previous criteria" - selection screen is now cleared
*&      on its first display (removes values pulled in from SAP memory
*&      (SPA/GPA, MEMORY ID) and from the previous run).
*&   LEAVE TO TRANSACTION only when started through the T-code, so the
*&      program no longer dumps / jumps when run from SE38/SA38.
*& Fixes #1, #2, #3, #5, #6 are in the _S01 / _F01 includes - see
*& TEST_FINDINGS_FIXES.md in this folder.
*&---------------------------------------------------------------------*
REPORT zotcr_sales_margin_report.

INCLUDE zotcr_sales_margin_report_top.
INCLUDE zotcr_sales_margin_report_s01.
INCLUDE zotcr_sales_margin_report_f01.

DATA:
  gv_sscr_cleared TYPE abap_bool,
  go_report       TYPE REF TO lcl_report.

CONSTANTS:
  gc_tcode TYPE sy-tcode VALUE 'ZOTCR_SALES_MARGIN'.

*----------------------------------------------------------------------*
* Test #4: start every run with an empty selection screen.
* SPA/GPA (MEMORY ID) values are filled in AFTER INITIALIZATION, so the
* clear has to happen at the first AT SELECTION-SCREEN OUTPUT.
*----------------------------------------------------------------------*
AT SELECTION-SCREEN OUTPUT.

  IF gv_sscr_cleared = abap_false.
    gv_sscr_cleared = abap_true.
    PERFORM clear_select_options.
  ENDIF.

AT SELECTION-SCREEN ON VALUE-REQUEST FOR p_layout.

  DATA:
    ls_variant TYPE disvariant.

  ls_variant-report = sy-repid.

  CALL FUNCTION 'REUSE_ALV_VARIANT_F4'
    EXPORTING
      is_variant = ls_variant
      i_save     = 'A'
    IMPORTING
      es_variant = ls_variant
    EXCEPTIONS
      not_found  = 1
      OTHERS     = 2.

  IF sy-subrc = 0.
    p_layout = ls_variant-variant.
  ENDIF.

START-OF-SELECTION.

  CREATE OBJECT go_report.

  go_report->get_data( ).

  go_report->display_alv( ).

  " Restart the transaction so Back shows a fresh (cleared) screen.
  " Only valid when started via the T-code (not from SE38 / SA38).
  IF sy-tcode = gc_tcode.
    LEAVE TO TRANSACTION gc_tcode.
  ENDIF.

*&---------------------------------------------------------------------*
*& Form CLEAR_SELECT_OPTIONS
*&---------------------------------------------------------------------*
*& Clears every SELECT-OPTION of this report generically, so it keeps
*& working when select-options are added to _S01 later.
*& Parameters (checkboxes, radio buttons, P_LAYOUT) are left alone.
*&---------------------------------------------------------------------*
FORM clear_select_options.

  DATA:
    lt_params TYPE STANDARD TABLE OF rsparams,
    lv_name   TYPE string.

  FIELD-SYMBOLS:
    <ls_param> TYPE rsparams,
    <lt_range> TYPE STANDARD TABLE,
    <ls_range> TYPE any.

  CALL FUNCTION 'RS_REFRESH_FROM_SELECTOPTIONS'
    EXPORTING
      curr_report     = sy-repid
    TABLES
      selection_table = lt_params
    EXCEPTIONS
      not_found       = 1
      no_report       = 2
      OTHERS          = 3.
  IF sy-subrc <> 0.
    RETURN.
  ENDIF.

  SORT lt_params BY selname.
  DELETE ADJACENT DUPLICATES FROM lt_params COMPARING selname.

  LOOP AT lt_params ASSIGNING <ls_param> WHERE kind = 'S'.
    lv_name = |{ <ls_param>-selname }[]|.
    ASSIGN (lv_name) TO <lt_range>.
    IF sy-subrc = 0.
      CLEAR <lt_range>.
    ENDIF.
    lv_name = <ls_param>-selname.
    ASSIGN (lv_name) TO <ls_range>.     " header line
    IF sy-subrc = 0.
      CLEAR <ls_range>.
    ENDIF.
  ENDLOOP.

ENDFORM.
