*&---------------------------------------------------------------------*
*& Report ZTM_FO_CREATE_CARR_INVOICE_TST
*&---------------------------------------------------------------------*
*& Performance rework (90133 TM1 - Top 10 background jobs).
*& Business logic is unchanged except where a comment says "FIX".
*& Main changes (details in README.md next to this file):
*&  - No nested LOOP ... WHERE on standard tables: single-pass group
*&    processing, sorted/hashed lookups, BINARY SEARCH everywhere.
*&  - All row-by-row UPDATE ztm_carr_invoice replaced by one array
*&    UPDATE per stage (lcl_db). Rows are built from the full DB image,
*&    so no column is blanked (FIX: the earlier 90133 array UPDATE wrote
*&    initial values into every column it did not fill).
*&  - FOR ALL ENTRIES driver tables are de-duplicated; narrow field lists.
*&  - Removed DB reads and loops whose results were never used
*&    (TORDRF 58/001 DTR reads, LT_FO_ID1, LT_ALL_CAHRGE, doc-flow
*&    filter loop) and the unreachable block after CHECK 1 = 2.
*&---------------------------------------------------------------------*
REPORT ztm_fo_create_carr_invoice_tst.

*----------------------------------------------------------------------*
* Types
*----------------------------------------------------------------------*
TYPES: rng_btd_tco_po TYPE RANGE OF /scmtms/btd_type_code,
       rng_tor_cat    TYPE RANGE OF /scmtms/tor_category,
       rng_tor_type   TYPE RANGE OF /scmtms/tor_type,
       rng_lifecycle  TYPE RANGE OF /scmtms/sfir_lc_status,
       rng_status     TYPE RANGE OF ztm_de_status.

TYPES:
  BEGIN OF gty_s_doc_flow_relation,
    source_key TYPE /bobf/conf_key,
    target_key TYPE /bobf/conf_key,
    relshp     TYPE /scmtms/doc_flow_relshp,
  END OF gty_s_doc_flow_relation,
  gty_ts_doc_flow_relation TYPE SORTED TABLE OF gty_s_doc_flow_relation
    WITH NON-UNIQUE KEY primary_key COMPONENTS source_key target_key
    WITH NON-UNIQUE SORTED KEY target_key COMPONENTS target_key.

TYPES: tt_carr_invoice TYPE STANDARD TABLE OF ztm_carr_invoice WITH DEFAULT KEY.

TYPES: BEGIN OF ty_inv_key,
         zuniqkey      TYPE ztm_carr_invoice-zuniqkey,
         zuinqkey_item TYPE ztm_carr_invoice-zuinqkey_item,
       END OF ty_inv_key,
       tt_inv_key TYPE HASHED TABLE OF ty_inv_key WITH UNIQUE KEY zuniqkey zuinqkey_item.

" Same component order/types as the original inline SELECT result,
" because rows are appended to ZTM_TT_TORDRF.
TYPES: BEGIN OF ty_tordrf,
         btd_id     TYPE /scmtms/d_tordrf-btd_id,
         db_key     TYPE /scmtms/d_torrot-db_key,
         tor_id     TYPE /scmtms/d_torrot-tor_id,
         tor_cat    TYPE /scmtms/d_torrot-tor_cat,
         tor_type   TYPE /scmtms/d_torrot-tor_type,
         bl_number  TYPE /scmtms/d_torrot-bl_number,
         tsp        TYPE /scmtms/d_torrot-tsp,
         tspid      TYPE /scmtms/d_torrot-tspid,
         parent_key TYPE /scmtms/d_tordrf-parent_key,
         btd_tco    TYPE /scmtms/d_tordrf-btd_tco,
         flag       TYPE /scmtms/d_torrot-lc_comp_set_man,
         flag1      TYPE /scmtms/d_torrot-lc_comp_set_man,
       END OF ty_tordrf,
       tt_tordrf TYPE STANDARD TABLE OF ty_tordrf WITH DEFAULT KEY.

TYPES: BEGIN OF ty_dtr,
         parent_key TYPE /scmtms/d_tordrf-parent_key,
         btd_tco    TYPE /scmtms/d_tordrf-btd_tco,
         btd_id     TYPE /scmtms/d_tordrf-btd_id,
         db_key     TYPE /scmtms/d_torrot-db_key,
         tor_id     TYPE /scmtms/d_torrot-tor_id,
         tor_type   TYPE /scmtms/d_torrot-tor_type,
         trq_id     TYPE /scmtms/d_torrot-tor_id,   " as in original (TOR_ID AS TRQ_ID)
         trq_type   TYPE /scmtms/d_torrot-tor_type, " as in original (TOR_TYPE AS TRQ_TYPE)
         tor_cat    TYPE /scmtms/d_torrot-tor_cat,
       END OF ty_dtr,
       tt_dtr TYPE STANDARD TABLE OF ty_dtr WITH DEFAULT KEY.

TYPES: BEGIN OF ty_dtr_trq,
         trq_id   TYPE /scmtms/d_trqrot-trq_id,
         trq_type TYPE /scmtms/d_trqrot-trq_type,
       END OF ty_dtr_trq.

TYPES: BEGIN OF ty_partner,
         partner      TYPE but000-partner,
         partner_guid TYPE but000-partner_guid,
         idnumber     TYPE but0id-idnumber,
       END OF ty_partner.

TYPES: BEGIN OF ty_car_ref,
         carrier         TYPE ztm_carr_invoice-carrier,
         zzcarier_ref_no TYPE ztm_carr_invoice-zzcarier_ref_no,
       END OF ty_car_ref.

TYPES: BEGIN OF ty_car_tor,
         carrier TYPE ztm_carr_invoice-carrier,
         tor_id  TYPE ztm_carr_invoice-tor_id,
       END OF ty_car_tor.

TYPES: BEGIN OF ty_po_inv,
         btd_id1       TYPE /scmtms/btd_id,
         zuniqkey      TYPE ztm_carr_invoice-zuniqkey,
         zuinqkey_item TYPE ztm_carr_invoice-zuinqkey_item,
       END OF ty_po_inv.

TYPES: BEGIN OF ty_old_fo,
         zuniqkey      TYPE ztm_carr_invoice-zuniqkey,
         zuinqkey_item TYPE ztm_carr_invoice-zuinqkey_item,
         tor_id        TYPE ztm_carr_invoice-tor_id,
       END OF ty_old_fo.

TYPES: BEGIN OF ty_party_key,
         parent_key TYPE /bobf/conf_key,
         party_uuid TYPE /scmtms/s_tor_party_k-party_uuid,
       END OF ty_party_key.

TYPES: BEGIN OF ty_btd_cnt,
         btd_id TYPE /scmtms/d_tordrf-btd_id,
         cnt    TYPE i,
       END OF ty_btd_cnt.

*----------------------------------------------------------------------*
* Selection screen (unchanged)
*----------------------------------------------------------------------*
DATA: ls_zuniqkey      TYPE ztm_de_uniqkey,
      ls_zuinqkey_item TYPE ztm_de_uniqkeyitem,
      ls_filename      TYPE ztm_de_file,
      ls_createdon     TYPE erdat,
      ls_createdby     TYPE ernam,
      ls_createdtime   TYPE ztm_de_crtime,
      ls_status        TYPE ztm_de_status,
      ls_recprocess    TYPE ztm_de_reccnt.

SELECT-OPTIONS: s_zukey  FOR ls_zuniqkey,
                s_zuitm  FOR ls_zuinqkey_item,
                s_file   FOR ls_filename,
                s_cr_dat FOR ls_createdon,
                s_cr_by  FOR ls_createdby,
                s_cr_tim FOR ls_createdtime,
                s_status FOR ls_status,
                s_recpro FOR ls_recprocess NO INTERVALS NO-EXTENSION.
PARAMETERS: p_commit TYPE flag DEFAULT 'X'.

*----------------------------------------------------------------------*
* Global data
*----------------------------------------------------------------------*
DATA: lt_ztm_carr_invoice     TYPE tt_carr_invoice,
      lt_ztm_carr_invoice_inv TYPE tt_carr_invoice,
      lt_ztm_carr_invoice_eml TYPE tt_carr_invoice,
      lt_d_tordrf             TYPE tt_tordrf,
      lt_d_tordrf1            TYPE tt_tordrf,
      lt_d_tordrf2            TYPE tt_tordrf,
      lt_dtr_tmp              TYPE tt_dtr,
      lt_dtr                  TYPE tt_dtr,
      lt_dtr_trq              TYPE SORTED TABLE OF ty_dtr_trq WITH NON-UNIQUE KEY trq_id,
      lt_partner              TYPE SORTED TABLE OF ty_partner
                                WITH NON-UNIQUE KEY idnumber
                                WITH NON-UNIQUE SORTED KEY bp COMPONENTS partner,
      lt_po_keys              TYPE SORTED TABLE OF /scmtms/btd_id WITH UNIQUE KEY table_line,
      lt_po_inv               TYPE SORTED TABLE OF ty_po_inv WITH NON-UNIQUE KEY btd_id1,
      lt_err_keys             TYPE tt_inv_key,
      lt_doc_flow             TYPE /scmtms/t_doc_flow,
      lt_doc_flow_relation    TYPE gty_ts_doc_flow_relation,
      lt_tor_key              TYPE /bobf/t_frw_key,
      lt_tor_party            TYPE /scmtms/t_tor_party_k,
      lt_party_idx            TYPE HASHED TABLE OF ty_party_key WITH UNIQUE KEY parent_key party_uuid,
      lt_tor_root_d           TYPE ztm_tt_tor_key,
      lt_ztm_but000           TYPE ztm_tt_but000,
      it_mod                  TYPE /bobf/t_frw_modification,
      ct_mod                  TYPE /bobf/t_frw_modification,
      ls_tor_party_d          TYPE /scmtms/s_tor_party_k,
      lt_const_btd_tco_po     TYPE rng_btd_tco_po,
      lt_const_lifecycle      TYPE rng_lifecycle,
      lt_const_tor_cat        TYPE rng_tor_cat,
      lt_const_tor_type       TYPE rng_tor_type,
      lt_const_tor_type_old   TYPE rng_tor_type,
      lt_const_status         TYPE rng_status,
      lv_po                   TYPE /scmtms/btd_id,
      lv_tor                  TYPE /scmtms/trq_id,
      lv_str                  TYPE string,
      lv_fo                   TYPE string,
      v_cnt                   TYPE i,
      v_qrf_delay_time        TYPE i,
      v_qrf_do                TYPE i.

DATA: gt_zbc_const_maint TYPE zbc_const_maint_tt.

* Application log objects (used by include ZTM_FO_CREATE_CARR_INVOICE_F01)
DATA: wa_log_gs TYPE bal_s_log,
      wa_handle TYPE balloghndl,
      msg_ls    TYPE bal_s_msg,
      wa_msg_ls TYPE bal_s_msg,
      lt_msg_l  TYPE bal_tt_msg.
DATA: handle_lt TYPE bal_t_logh.
DATA: gv_srno TYPE i.
DATA l_s_mdef TYPE bal_s_mdef.
DATA: glv_error_flag_gv    TYPE i,
      glv_record_num       TYPE i,
      lv_error_rec_cnt     TYPE i,
      lv_parked_rec_cnt    TYPE i,
      lv_processed_rec_cnt TYPE i,
      lv_new_rec_cnt       TYPE i.
DATA: go_log       TYPE REF TO /scwm/cl_log,
      gs_log       TYPE bal_s_log,
      gv_logh      TYPE balloghndl,
      lv_loghandle TYPE balloghndl.

CONSTANTS: c_scope TYPE program VALUE 'ZTM_FREIGHT_SETTLEMENT_EXC_N'.
CONSTANTS:
  c_object_conv TYPE balobj_d  VALUE 'ZTM_CARR',
  c_subobj_site TYPE balsubobj VALUE 'ZTM_CR_INV'.
CONSTANTS:
  c_probclass_very_high TYPE bal_s_msg-probclass VALUE '1',
  c_probclass_high      TYPE bal_s_msg-probclass VALUE '2',
  c_probclass_medium    TYPE bal_s_msg-probclass VALUE '3',
  c_probclass_low       TYPE bal_s_msg-probclass VALUE '4',
  c_probclass_none      TYPE bal_s_msg-probclass VALUE ' '.

*----------------------------------------------------------------------*
* Local helper classes
*----------------------------------------------------------------------*
CLASS lcl_db DEFINITION FINAL.
  PUBLIC SECTION.
    "! Full DB image of every selected row; update rows are built from it
    CLASS-DATA mt_orig TYPE HASHED TABLE OF ztm_carr_invoice
                       WITH UNIQUE KEY zuniqkey zuinqkey_item.
    CLASS-METHODS queue
      IMPORTING iv_key     TYPE ztm_carr_invoice-zuniqkey
                iv_item    TYPE ztm_carr_invoice-zuinqkey_item
                iv_status  TYPE ztm_carr_invoice-status
                iv_message TYPE csequence
                iv_tor_id  TYPE ztm_carr_invoice-tor_id OPTIONAL
                iv_set_tor TYPE abap_bool DEFAULT abap_false.
    CLASS-METHODS flush.
  PRIVATE SECTION.
    CLASS-DATA mt_upd TYPE SORTED TABLE OF ztm_carr_invoice
                      WITH UNIQUE KEY zuniqkey zuinqkey_item.
ENDCLASS.

CLASS lcl_log DEFINITION FINAL.
  PUBLIC SECTION.
    CLASS-METHODS add
      IMPORTING iv_type TYPE symsgty
                iv_v1   TYPE csequence
                iv_v2   TYPE csequence OPTIONAL.
    CLASS-METHODS flush.
    CLASS-METHODS strip0
      IMPORTING iv_val        TYPE clike
      RETURNING VALUE(rv_val) TYPE string.
ENDCLASS.

*----------------------------------------------------------------------*
* START-OF-SELECTION
*----------------------------------------------------------------------*
START-OF-SELECTION.

  PERFORM app_log_create.

*--- Constants: one pass instead of six loops ---------------------------
  SELECT name, scope, line, sign, optio, low, high
    FROM zbc_const_maint
    INTO CORRESPONDING FIELDS OF TABLE @gt_zbc_const_maint
    WHERE scope   = @c_scope
      AND date_fr LE @sy-datum
      AND date_to GE @sy-datum
      AND active  = 'X'.

  LOOP AT gt_zbc_const_maint INTO DATA(wa_zbc).
    CASE wa_zbc-name.
      WHEN 'BTD_TCO_PO'.
        APPEND VALUE #( sign = wa_zbc-sign option = wa_zbc-optio low = wa_zbc-low high = wa_zbc-high ) TO lt_const_btd_tco_po.
      WHEN 'INV_STATUS'.
        APPEND VALUE #( sign = wa_zbc-sign option = wa_zbc-optio low = wa_zbc-low high = wa_zbc-high ) TO lt_const_lifecycle.
      WHEN 'TOR_CAT'.
        APPEND VALUE #( sign = wa_zbc-sign option = wa_zbc-optio low = wa_zbc-low high = wa_zbc-high ) TO lt_const_tor_cat.
      WHEN 'EXC_STATUS'.
        APPEND VALUE #( sign = wa_zbc-sign option = wa_zbc-optio low = wa_zbc-low high = wa_zbc-high ) TO lt_const_status.
      WHEN 'TOR_TYPE'.
        APPEND VALUE #( sign = wa_zbc-sign option = wa_zbc-optio low = wa_zbc-low high = wa_zbc-high ) TO lt_const_tor_type.
      WHEN 'TOR_TYPE_OLD'.
        APPEND VALUE #( sign = wa_zbc-sign option = wa_zbc-optio low = wa_zbc-low high = wa_zbc-high ) TO lt_const_tor_type_old.
    ENDCASE.
  ENDLOOP.
  READ TABLE gt_zbc_const_maint INTO wa_zbc WITH KEY name = 'QRF_DO'.
  IF sy-subrc = 0.
    v_qrf_do = wa_zbc-low.
  ENDIF.
  READ TABLE gt_zbc_const_maint INTO wa_zbc WITH KEY name = 'QRF_DELAY_TIME'.
  IF sy-subrc = 0.
    v_qrf_delay_time = wa_zbc-low.
  ENDIF.

*--- Z table data --------------------------------------------------------
  SELECT * FROM ztm_carr_invoice
    INTO TABLE @lt_ztm_carr_invoice
    WHERE zuniqkey      IN @s_zukey
      AND zuinqkey_item IN @s_zuitm
      AND filename      IN @s_file
      AND createdon     IN @s_cr_dat
      AND createdby     IN @s_cr_by
      AND createdtime   IN @s_cr_tim
      AND inv_typ       = ''          " only Freight Invoices through TM
      AND status        IN @s_status
      AND fb60_flag     = ''          " Defect 179
      AND status NOT IN @lt_const_status.

  " 189448: limit number of records processed
  IF s_recpro[] IS NOT INITIAL.
    SORT lt_ztm_carr_invoice BY zuniqkey zuinqkey_item.
    DATA(lv_max_rec) = CONV i( s_recpro[ 1 ]-low ).
    IF lines( lt_ztm_carr_invoice ) > lv_max_rec.
      DATA(lv_cut_from) = lv_max_rec + 1.
      DELETE lt_ztm_carr_invoice FROM lv_cut_from.
    ENDIF.
  ENDIF.

  DELETE lt_ztm_carr_invoice WHERE carr_scac IS INITIAL.

  " Full DB image for the array updates
  LOOP AT lt_ztm_carr_invoice INTO DATA(ls_orig).
    INSERT ls_orig INTO TABLE lcl_db=>mt_orig.
  ENDLOOP.

*--- Check: carrier invoice already created (status CARRIER) -------------
  IF lt_ztm_carr_invoice IS NOT INITIAL.
    " Spool counts
    WRITE: / |Total Number of Records to process = { lines( lt_ztm_carr_invoice ) }|.
    DATA(lv_cnt_new) = REDUCE i( INIT n = 0 FOR r IN lt_ztm_carr_invoice WHERE ( status = 'NEW' )    NEXT n = n + 1 ).
    DATA(lv_cnt_err) = REDUCE i( INIT n = 0 FOR r IN lt_ztm_carr_invoice WHERE ( status = 'ERROR' )  NEXT n = n + 1 ).
    DATA(lv_cnt_prk) = REDUCE i( INIT n = 0 FOR r IN lt_ztm_carr_invoice WHERE ( status = 'PARKED' ) NEXT n = n + 1 ).
    IF lv_cnt_new > 0.
      WRITE: / |Total Number of Records to process with status NEW = { lv_cnt_new }|.
    ENDIF.
    IF lv_cnt_err > 0.
      WRITE: / |Total Number of Records to process with status ERROR = { lv_cnt_err }|.
    ENDIF.
    IF lv_cnt_prk > 0.
      WRITE: / |Total Number of Records to process with status PARKED = { lv_cnt_prk }|.
    ENDIF.

    " Distinct driver, only the 3 columns needed (was SELECT * with duplicates)
    DATA lt_car_ref TYPE SORTED TABLE OF ty_car_ref WITH UNIQUE KEY carrier zzcarier_ref_no.
    LOOP AT lt_ztm_carr_invoice ASSIGNING FIELD-SYMBOL(<fs_inv>).
      INSERT VALUE #( carrier = <fs_inv>-carrier zzcarier_ref_no = <fs_inv>-zzcarier_ref_no ) INTO TABLE lt_car_ref.
    ENDLOOP.

    SELECT carrier, zzcarier_ref_no, carr_invoice
      FROM ztm_carr_invoice
      INTO TABLE @DATA(lt_ztm_carr_invoice_i)
      FOR ALL ENTRIES IN @lt_car_ref
      WHERE carrier         = @lt_car_ref-carrier
        AND zzcarier_ref_no = @lt_car_ref-zzcarier_ref_no
        AND status          = 'CARRIER'
        AND inv_typ         = ''
        AND fb60_flag       = ''
        AND carr_invoice    <> ''.
    IF sy-subrc = 0.
      SORT lt_ztm_carr_invoice_i BY carrier zzcarier_ref_no.
      LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
        CLEAR <fs_inv>-type.
        READ TABLE lt_ztm_carr_invoice_i INTO DATA(wa_dup)
             WITH KEY carrier         = <fs_inv>-carrier
                      zzcarier_ref_no = <fs_inv>-zzcarier_ref_no
             BINARY SEARCH.
        IF sy-subrc = 0.
          lv_error_rec_cnt = lv_error_rec_cnt + 1.
          <fs_inv>-type        = 'X'.
          <fs_inv>-status      = 'ERROR'.
          <fs_inv>-message     = |Duplicate Carrier Invoice: { lcl_log=>strip0( wa_dup-carr_invoice ) }|.
          <fs_inv>-changedby   = sy-uname.
          <fs_inv>-changedon   = sy-datum.
          <fs_inv>-changedtime = sy-uzeit.
          lcl_log=>add( iv_type = 'E' iv_v1 = <fs_inv>-message ).
          lcl_db=>queue( iv_key = <fs_inv>-zuniqkey iv_item = <fs_inv>-zuinqkey_item
                         iv_status = <fs_inv>-status iv_message = <fs_inv>-message ).
        ELSE.
          <fs_inv>-type = 'Y'.
        ENDIF.
      ENDLOOP.
      lcl_db=>flush( ).
      DELETE lt_ztm_carr_invoice WHERE type = 'X' AND status = 'ERROR'.
    ENDIF.
  ENDIF.

*--- Check: multiple invoices for Carrier / PO (keep latest) -------------
*    Single pass over a table sorted by group + newest first
*    (was: nested LOOP ... WHERE, O(n^2))
  SORT lt_ztm_carr_invoice BY carrier po createdon DESCENDING createdtime DESCENDING.
  DATA: lv_grp_carrier TYPE ztm_carr_invoice-carrier,
        lv_grp_po      TYPE ztm_carr_invoice-po,
        lv_grp_started TYPE abap_bool.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    IF lv_grp_started = abap_true
       AND <fs_inv>-carrier = lv_grp_carrier
       AND <fs_inv>-po      = lv_grp_po.
      lv_error_rec_cnt = lv_error_rec_cnt + 1.
      <fs_inv>-type        = 'X'.
      <fs_inv>-status      = 'ERROR'.
      <fs_inv>-message     = 'Multiple Invoices for Carrier / FO Combination. Process Later.'.
      <fs_inv>-changedby   = sy-uname.
      <fs_inv>-changedon   = sy-datum.
      <fs_inv>-changedtime = sy-uzeit.
      lcl_log=>add( iv_type = 'E' iv_v1 = <fs_inv>-message ).
      lcl_db=>queue( iv_key = <fs_inv>-zuniqkey iv_item = <fs_inv>-zuinqkey_item
                     iv_status = <fs_inv>-status iv_message = <fs_inv>-message ).
    ELSE.
      <fs_inv>-type  = 'Y'.
      lv_grp_carrier = <fs_inv>-carrier.
      lv_grp_po      = <fs_inv>-po.
      lv_grp_started = abap_true.
    ENDIF.
  ENDLOOP.
  lcl_db=>flush( ).
  lcl_log=>flush( ).

  DELETE lt_ztm_carr_invoice WHERE type = 'X' AND status = 'ERROR'.

  IF lv_error_rec_cnt > 0 AND lt_ztm_carr_invoice IS INITIAL.
    WRITE: / |Total Number of Invoices processed with Status Error =  { lv_error_rec_cnt }|.
  ENDIF.

*--- Business partners by SCAC ------------------------------------------
  DATA lt_scac TYPE SORTED TABLE OF bu_id_number WITH UNIQUE KEY table_line.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    INSERT CONV bu_id_number( <fs_inv>-carr_scac ) INTO TABLE lt_scac.
  ENDLOOP.
  IF lt_scac IS NOT INITIAL.
    SELECT a~partner, a~partner_guid, b~idnumber
      FROM but000 AS a
      INNER JOIN but0id AS b ON a~partner = b~partner
      INTO TABLE @lt_partner
      FOR ALL ENTRIES IN @lt_scac
      WHERE b~type     = 'BUP006'
        AND b~idnumber = @lt_scac-table_line.
  ENDIF.

*--- Freight orders per PO ----------------------------------------------
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    lv_po = |{ <fs_inv>-po ALPHA = IN }|.
    INSERT lv_po INTO TABLE lt_po_keys.
    INSERT VALUE #( btd_id1 = lv_po zuniqkey = <fs_inv>-zuniqkey zuinqkey_item = <fs_inv>-zuinqkey_item )
           INTO TABLE lt_po_inv.
  ENDLOOP.

  IF lt_po_keys IS NOT INITIAL.
    SELECT d~btd_id, r~db_key, r~tor_id, r~tor_cat, r~tor_type, r~bl_number,
           r~tsp, r~tspid, d~parent_key, d~btd_tco
      FROM /scmtms/d_torrot AS r
      INNER JOIN /scmtms/d_tordrf AS d ON r~db_key = d~parent_key
      INTO CORRESPONDING FIELDS OF TABLE @lt_d_tordrf
      FOR ALL ENTRIES IN @lt_po_keys
      WHERE d~btd_tco IN @lt_const_btd_tco_po
        AND d~btd_id  = @lt_po_keys-table_line
        AND r~tor_cat  IN @lt_const_tor_cat
        AND r~tor_type IN @lt_const_tor_type
        AND ( r~lifecycle = '02' OR r~lifecycle = '01' ).

    "--- EDI Document 164199: pre-TM-optimization FO types -> EDI-R -------
    DATA: lt_old_fo  TYPE HASHED TABLE OF ty_old_fo WITH UNIQUE KEY zuniqkey zuinqkey_item,
          lt_old_btd TYPE HASHED TABLE OF /scmtms/d_tordrf-btd_id WITH UNIQUE KEY table_line.
    " Note: as before, an empty TOR_TYPE_OLD range matches every FO.
    LOOP AT lt_d_tordrf ASSIGNING FIELD-SYMBOL(<fs_tordrf>) WHERE tor_type IN lt_const_tor_type_old.
      LOOP AT lt_po_inv ASSIGNING FIELD-SYMBOL(<fs_po_inv>) WHERE btd_id1 = <fs_tordrf>-btd_id.
        ASSIGN lt_old_fo[ zuniqkey = <fs_po_inv>-zuniqkey zuinqkey_item = <fs_po_inv>-zuinqkey_item ]
               TO FIELD-SYMBOL(<fs_old>).
        IF sy-subrc = 0.
          <fs_old>-tor_id = <fs_tordrf>-tor_id.     " last one wins, as before
        ELSE.
          INSERT VALUE #( zuniqkey = <fs_po_inv>-zuniqkey zuinqkey_item = <fs_po_inv>-zuinqkey_item
                          tor_id = <fs_tordrf>-tor_id ) INTO TABLE lt_old_fo.
        ENDIF.
        INSERT <fs_tordrf>-btd_id INTO TABLE lt_old_btd.
      ENDLOOP.
    ENDLOOP.

    IF lt_old_fo IS NOT INITIAL.
      LOOP AT lt_old_fo ASSIGNING <fs_old>.
        lcl_db=>queue( iv_key = <fs_old>-zuniqkey iv_item = <fs_old>-zuinqkey_item
                       iv_status = 'EDI-R'
                       iv_message = 'Pre-TM Optimization FO Type Determined. EDI Invoice Relevant'
                       iv_tor_id = <fs_old>-tor_id iv_set_tor = abap_true ).
      ENDLOOP.
      lcl_db=>flush( ).

      LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
        IF line_exists( lt_old_fo[ zuniqkey = <fs_inv>-zuniqkey zuinqkey_item = <fs_inv>-zuinqkey_item ] ).
          DELETE lt_ztm_carr_invoice.
        ENDIF.
      ENDLOOP.
      LOOP AT lt_po_inv ASSIGNING <fs_po_inv>.
        IF line_exists( lt_old_fo[ zuniqkey = <fs_po_inv>-zuniqkey zuinqkey_item = <fs_po_inv>-zuinqkey_item ] ).
          DELETE lt_po_inv.
        ENDIF.
      ENDLOOP.
      LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
        IF line_exists( lt_old_btd[ table_line = <fs_tordrf>-btd_id ] ).
          DELETE lt_d_tordrf.
        ENDIF.
      ENDLOOP.
    ENDIF.

    IF lt_ztm_carr_invoice IS INITIAL.
      RETURN.
    ENDIF.

    "--- BOL number (BTD type ZBL) per FO ----------------------------------
    DATA lt_fo_parent TYPE SORTED TABLE OF /scmtms/d_tordrf-parent_key WITH UNIQUE KEY table_line.
    LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
      INSERT <fs_tordrf>-parent_key INTO TABLE lt_fo_parent.
    ENDLOOP.
    IF lt_fo_parent IS NOT INITIAL.
      SELECT parent_key, btd_id
        FROM /scmtms/d_tordrf
        INTO TABLE @DATA(lt_d_tordrf_bol)
        FOR ALL ENTRIES IN @lt_fo_parent
        WHERE btd_tco    = 'ZBL'
          AND parent_key = @lt_fo_parent-table_line.
      SORT lt_d_tordrf_bol BY parent_key.
      LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
        READ TABLE lt_d_tordrf_bol INTO DATA(wa_bol)
             WITH KEY parent_key = <fs_tordrf>-parent_key BINARY SEARCH.
        IF sy-subrc = 0.
          <fs_tordrf>-bl_number = wa_bol-btd_id.
        ENDIF.
      ENDLOOP.
    ENDIF.
    " (Removed: SELECTs of BTD types 001/58 into LT_D_TORDRF_DTR*; result never used.)
  ENDIF.

*--- Multiple FO for one PO -> FLAG = 'X' (was MODIFY ... WHERE in a loop) --
  DATA lt_btd_cnt TYPE HASHED TABLE OF ty_btd_cnt WITH UNIQUE KEY btd_id.
  LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
    CLEAR: <fs_tordrf>-flag, <fs_tordrf>-flag1.
    ASSIGN lt_btd_cnt[ btd_id = <fs_tordrf>-btd_id ] TO FIELD-SYMBOL(<fs_cnt>).
    IF sy-subrc = 0.
      <fs_cnt>-cnt = <fs_cnt>-cnt + 1.
    ELSE.
      INSERT VALUE #( btd_id = <fs_tordrf>-btd_id cnt = 1 ) INTO TABLE lt_btd_cnt.
    ENDIF.
  ENDLOOP.
  LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
    IF lt_btd_cnt[ btd_id = <fs_tordrf>-btd_id ]-cnt > 1.
      <fs_tordrf>-flag = 'X'.
    ENDIF.
  ENDLOOP.

  SORT lt_d_tordrf BY btd_id flag.
  lt_d_tordrf1 = lt_d_tordrf.
  SORT lt_d_tordrf1 BY btd_id bl_number flag.

*--- DEF111: inbound delivery (DTR ZID1) check --------------------------
  IF lt_po_keys IS NOT INITIAL.
    SELECT tordrf~parent_key, tordrf~btd_tco, tordrf~btd_id,
           torrot~db_key, torrot~tor_id, torrot~tor_type, torrot~tor_type AS trq_type,
           torrot~tor_cat
      FROM /scmtms/d_tordrf AS tordrf
      INNER JOIN /scmtms/d_torrot AS torrot ON torrot~db_key = tordrf~parent_key
      INTO CORRESPONDING FIELDS OF TABLE @lt_dtr_tmp
      FOR ALL ENTRIES IN @lt_po_keys
      WHERE tordrf~btd_id = @lt_po_keys-table_line.

    IF lt_dtr_tmp IS NOT INITIAL.
      DATA lt_dtr_parent TYPE SORTED TABLE OF /scmtms/d_tordrf-parent_key WITH UNIQUE KEY table_line.
      LOOP AT lt_dtr_tmp ASSIGNING FIELD-SYMBOL(<fs_dtr_tmp>).
        INSERT <fs_dtr_tmp>-parent_key INTO TABLE lt_dtr_parent.
      ENDLOOP.

      SELECT tordrf~parent_key, tordrf~btd_tco, tordrf~btd_id,
             torrot~db_key, torrot~tor_id, torrot~tor_type, torrot~tor_id AS trq_id,
             torrot~tor_type AS trq_type, torrot~tor_cat
        FROM /scmtms/d_tordrf AS tordrf
        INNER JOIN /scmtms/d_torrot AS torrot ON torrot~db_key = tordrf~parent_key
        INTO CORRESPONDING FIELDS OF TABLE @lt_dtr
        FOR ALL ENTRIES IN @lt_dtr_parent
        WHERE tordrf~parent_key = @lt_dtr_parent-table_line
          AND tordrf~btd_tco    = '1123'.

      IF lt_dtr IS NOT INITIAL.
        DATA lt_trq_ids TYPE SORTED TABLE OF /scmtms/d_torrot-tor_id WITH UNIQUE KEY table_line.
        LOOP AT lt_dtr ASSIGNING FIELD-SYMBOL(<fs_dtr>).
          CLEAR: <fs_dtr>-trq_type, <fs_dtr>-trq_id.
          <fs_dtr>-trq_id = |{ <fs_dtr>-btd_id ALPHA = IN }|.
          INSERT CONV /scmtms/d_torrot-tor_id( |{ <fs_dtr>-btd_id ALPHA = IN }| ) INTO TABLE lt_trq_ids.
        ENDLOOP.

        IF lt_trq_ids IS NOT INITIAL.
          SELECT trq_id, trq_type
            FROM /scmtms/d_trqrot
            INTO TABLE @lt_dtr_trq
            FOR ALL ENTRIES IN @lt_trq_ids
            WHERE trq_id = @lt_trq_ids-table_line.

          LOOP AT lt_dtr ASSIGNING <fs_dtr>.
            CLEAR <fs_dtr>-trq_type.
            READ TABLE lt_dtr_trq INTO DATA(wa_dtr_trq1) WITH TABLE KEY trq_id = <fs_dtr>-trq_id.
            IF sy-subrc = 0.
              <fs_dtr>-trq_type = wa_dtr_trq1-trq_type.
            ENDIF.
          ENDLOOP.

          " STABLE sort + BINARY SEARCH returns the same first hit as the old linear READ
          SORT lt_dtr STABLE BY parent_key.
          LOOP AT lt_dtr_tmp ASSIGNING <fs_dtr_tmp>.
            CLEAR <fs_dtr_tmp>-trq_type.
            READ TABLE lt_dtr INTO DATA(wa_dtr1) WITH KEY parent_key = <fs_dtr_tmp>-parent_key BINARY SEARCH.
            IF sy-subrc = 0.
              <fs_dtr_tmp>-trq_type = wa_dtr1-trq_type.
            ENDIF.
          ENDLOOP.
        ENDIF.
      ENDIF.
    ENDIF.
  ENDIF.
  SORT lt_dtr_tmp STABLE BY btd_id tor_cat trq_type.
  SORT lt_dtr     STABLE BY parent_key tor_cat trq_type.

*--- Classify each invoice -------------------------------------------------
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    CLEAR: <fs_inv>-fb60_flag, <fs_inv>-type.
    lv_po = |{ <fs_inv>-po ALPHA = IN }|.

    " DEF111: DTR inbound must exist
    DATA(lv_dtr_ok) = abap_false.
    READ TABLE lt_dtr_tmp INTO DATA(wa_dtr_tmp)
         WITH KEY btd_id = lv_po tor_cat = 'FU' trq_type = 'ZID1' BINARY SEARCH.
    IF sy-subrc = 0.
      READ TABLE lt_dtr INTO DATA(wa_dtr)
           WITH KEY parent_key = wa_dtr_tmp-parent_key tor_cat = 'FU' trq_type = 'ZID1' BINARY SEARCH.
      IF sy-subrc = 0.
        lv_tor = |{ wa_dtr-btd_id ALPHA = IN }|.
        IF line_exists( lt_dtr_trq[ trq_id = lv_tor trq_type = 'ZID1' ] ).
          lv_dtr_ok = abap_true.
        ENDIF.
      ENDIF.
    ENDIF.
    IF lv_dtr_ok = abap_false.
      <fs_inv>-status  = 'PARKED'.
      <fs_inv>-message = |No Inbound Delivery found for PO { lcl_log=>strip0( lv_po ) }|.
      APPEND <fs_inv> TO lt_ztm_carr_invoice_eml.
      CONTINUE.
    ENDIF.

    READ TABLE lt_d_tordrf INTO DATA(wa_d_tordrf) WITH KEY btd_id = lv_po BINARY SEARCH.
    IF sy-subrc <> 0.
      <fs_inv>-message = |No Freight Order found for PO { lcl_log=>strip0( lv_po ) }|.
      <fs_inv>-status  = 'ERROR'.
      APPEND <fs_inv> TO lt_ztm_carr_invoice_eml.
      CONTINUE.
    ENDIF.

    IF wa_d_tordrf-flag = 'X'.                       " multiple FO for one PO
      IF <fs_inv>-bol IS INITIAL.
        <fs_inv>-message = 'BOL missing'.
        CONTINUE.
      ENDIF.

      " Count FOs for PO/BOL: binary search + bounded scan (was full-table LOOP WHERE)
      " FIX: V_CNT is reset per invoice. Before, it was never reset after an
      " error, so every later multi-FO invoice was silently skipped, and the
      " errored invoice was appended to the e-mail list once per extra FO.
      CLEAR v_cnt.
      READ TABLE lt_d_tordrf1 TRANSPORTING NO FIELDS
           WITH KEY btd_id = lv_po bl_number = <fs_inv>-bol BINARY SEARCH.
      IF sy-subrc = 0.
        LOOP AT lt_d_tordrf1 ASSIGNING FIELD-SYMBOL(<fs_d1>) FROM sy-tabix.
          IF <fs_d1>-btd_id <> lv_po OR <fs_d1>-bl_number <> <fs_inv>-bol.
            EXIT.
          ENDIF.
          v_cnt = v_cnt + 1.
          IF v_cnt > 1.
            EXIT.
          ENDIF.
        ENDLOOP.
      ENDIF.
      IF v_cnt > 1.
        <fs_inv>-message = 'Multiple FOs found for PO/BOL Combination'.
        <fs_inv>-status  = 'ERROR'.
        APPEND <fs_inv> TO lt_ztm_carr_invoice_eml.
        CONTINUE.
      ENDIF.

      READ TABLE lt_d_tordrf1 ASSIGNING <fs_d1>
           WITH KEY btd_id = lv_po bl_number = <fs_inv>-bol flag = 'X' BINARY SEARCH.
      IF sy-subrc = 0.
        <fs_d1>-flag1 = 'X'.
        <fs_inv>-type = 'X'.
        APPEND <fs_inv> TO lt_ztm_carr_invoice_inv.
      ELSE.                                          " Defect 137
        <fs_inv>-message = 'No FO found'.
        <fs_inv>-status  = 'ERROR'.
        APPEND <fs_inv> TO lt_ztm_carr_invoice_eml.
      ENDIF.
    ELSE.
      <fs_inv>-type = 'X'.
      APPEND <fs_inv> TO lt_ztm_carr_invoice_inv.
    ENDIF.
  ENDLOOP.

*--- Persist ERROR / PARKED in one array UPDATE ---------------------------
  IF lt_ztm_carr_invoice_eml IS NOT INITIAL.
    LOOP AT lt_ztm_carr_invoice_eml ASSIGNING FIELD-SYMBOL(<fs_eml>).
      lcl_db=>queue( iv_key = <fs_eml>-zuniqkey iv_item = <fs_eml>-zuinqkey_item
                     iv_status = <fs_eml>-status iv_message = <fs_eml>-message ).
      lv_processed_rec_cnt = lv_processed_rec_cnt + 2.
      lcl_log=>add( iv_type = 'E' iv_v1 = <fs_eml>-message ).
      IF <fs_eml>-status = 'PARKED'.
        lv_parked_rec_cnt = lv_parked_rec_cnt + 1.
      ELSE.
        lv_error_rec_cnt = lv_error_rec_cnt + 1.
      ENDIF.
      lcl_log=>add( iv_type = 'E' iv_v1 = |Setting Status to "{ <fs_eml>-status }"| ).
    ENDLOOP.
    lcl_db=>flush( ).
    lcl_log=>flush( ).
  ENDIF.

  IF lt_ztm_carr_invoice_inv IS INITIAL.
*======================================================================*
* Nothing to create: spool + save log
*======================================================================*
    IF lv_error_rec_cnt > 0 AND lt_ztm_carr_invoice IS INITIAL.
      WRITE: / |Total Number of Invoices processed with Status Error =  { lv_error_rec_cnt }|.
    ELSEIF lv_parked_rec_cnt > 0 AND lt_ztm_carr_invoice IS INITIAL.
      WRITE: / |Total Number of Invoices processed with Status Parked =  { lv_parked_rec_cnt }|.
    ENDIF.
    IF p_commit IS NOT INITIAL.
      PERFORM app_log_save.
      CALL FUNCTION 'BAPI_TRANSACTION_COMMIT'.
    ENDIF.
    RETURN.
  ENDIF.

*======================================================================*
* Invoices to create
*======================================================================*
*--- Assign FO to each invoice ---------------------------------------------
  lt_d_tordrf2 = lt_d_tordrf1.
  SORT lt_d_tordrf1 BY btd_id bl_number flag flag1.
  SORT lt_d_tordrf2 BY btd_id bl_number.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING FIELD-SYMBOL(<fs_iv>) WHERE type = 'X'.
    CLEAR <fs_iv>-filename.
    lv_po = |{ <fs_iv>-po ALPHA = IN }|.
    READ TABLE lt_d_tordrf1 ASSIGNING <fs_d1>
         WITH KEY btd_id = lv_po bl_number = <fs_iv>-bol flag = 'X' flag1 = 'X' BINARY SEARCH.
    IF sy-subrc <> 0.
      READ TABLE lt_d_tordrf2 ASSIGNING <fs_d1> WITH KEY btd_id = lv_po BINARY SEARCH.
    ENDIF.
    IF sy-subrc = 0.
      <fs_iv>-filename = <fs_d1>-db_key.               " FO GUID
      <fs_iv>-tor_id   = <fs_d1>-tor_id.               " FO number
    ENDIF.
  ENDLOOP.

  " Copy FO onto the main table (hashed lookup instead of linear READ)
  DATA lt_inv_h TYPE HASHED TABLE OF ztm_carr_invoice WITH UNIQUE KEY zuniqkey zuinqkey_item.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    INSERT <fs_iv> INTO TABLE lt_inv_h.
  ENDLOOP.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    READ TABLE lt_inv_h ASSIGNING FIELD-SYMBOL(<fs_ih>)
         WITH TABLE KEY zuniqkey = <fs_inv>-zuniqkey zuinqkey_item = <fs_inv>-zuinqkey_item.
    IF sy-subrc = 0.
      <fs_inv>-tor_id   = <fs_ih>-tor_id.
      <fs_inv>-filename = <fs_ih>-filename.
    ENDIF.
  ENDLOOP.
  FREE lt_inv_h.

*--- 189448 Scenario 1: several invoices for one Carrier/FO --------------
  DATA lt_car_tor TYPE SORTED TABLE OF ty_car_tor WITH UNIQUE KEY carrier tor_id.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    INSERT VALUE #( carrier = <fs_iv>-carrier tor_id = <fs_iv>-tor_id ) INTO TABLE lt_car_tor.
  ENDLOOP.
  IF lt_car_tor IS NOT INITIAL.
    SELECT carrier, tor_id, carr_invoice, type AS del_flg
      FROM ztm_carr_invoice
      INTO TABLE @DATA(lt_carr_invoice_tm)
      FOR ALL ENTRIES IN @lt_car_tor
      WHERE carrier = @lt_car_tor-carrier
        AND tor_id  = @lt_car_tor-tor_id
        AND carr_invoice IS NOT NULL.
  ENDIF.

  SORT lt_ztm_carr_invoice BY carrier tor_id zuniqkey zuinqkey_item.
  DATA: lv_grp_tor TYPE ztm_carr_invoice-tor_id.
  CLEAR: lv_grp_carrier, lv_grp_tor, lv_grp_started.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    IF NOT line_exists( lt_car_tor[ carrier = <fs_inv>-carrier tor_id = <fs_inv>-tor_id ] ).
      CONTINUE.
    ENDIF.
    IF lv_grp_started = abap_true
       AND <fs_inv>-carrier = lv_grp_carrier
       AND <fs_inv>-tor_id  = lv_grp_tor.
      lv_error_rec_cnt = lv_error_rec_cnt + 1.
      <fs_inv>-type        = 'X'.
      <fs_inv>-status      = 'ERROR'.
      <fs_inv>-message     = |{ lcl_log=>strip0( <fs_inv>-zuniqkey ) }-{ lcl_log=>strip0( <fs_inv>-zuinqkey_item ) }:Multiple Carrier Invoices for FO/SCAC Combination.|.
      <fs_inv>-changedby   = sy-uname.
      <fs_inv>-changedon   = sy-datum.
      <fs_inv>-changedtime = sy-uzeit.
      lcl_log=>add( iv_type = 'E' iv_v1 = <fs_inv>-message ).
      lcl_db=>queue( iv_key = <fs_inv>-zuniqkey iv_item = <fs_inv>-zuinqkey_item
                     iv_status = <fs_inv>-status iv_message = <fs_inv>-message ).
    ELSE.
      <fs_inv>-type  = 'Y'.
      lv_grp_carrier = <fs_inv>-carrier.
      lv_grp_tor     = <fs_inv>-tor_id.
      lv_grp_started = abap_true.
    ENDIF.
  ENDLOOP.
  PERFORM remove_errors.

*--- 189448 Scenario 2: open carrier invoice already exists for Carrier/FO --
  IF lt_carr_invoice_tm IS NOT INITIAL.
    DATA lt_sfir_ids TYPE SORTED TABLE OF ztm_carr_invoice-carr_invoice WITH UNIQUE KEY table_line.
    LOOP AT lt_carr_invoice_tm ASSIGNING FIELD-SYMBOL(<fs_tm>).
      INSERT <fs_tm>-carr_invoice INTO TABLE lt_sfir_ids.
    ENDLOOP.
    SELECT sfir_id
      FROM /scmtms/d_sf_rot
      INTO TABLE @DATA(lt_sf_det)
      FOR ALL ENTRIES IN @lt_sfir_ids
      WHERE sfir_id = @lt_sfir_ids-table_line
        AND lifecycle NOT IN @lt_const_lifecycle.   " not cancelled / not posted
    IF lt_sf_det IS NOT INITIAL.
      SORT lt_sf_det BY sfir_id.
      LOOP AT lt_carr_invoice_tm ASSIGNING <fs_tm>.
        READ TABLE lt_sf_det TRANSPORTING NO FIELDS WITH KEY sfir_id = <fs_tm>-carr_invoice BINARY SEARCH.
        IF sy-subrc <> 0.
          DELETE lt_carr_invoice_tm.
        ENDIF.
      ENDLOOP.
      SORT lt_carr_invoice_tm BY tor_id carrier.

      LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
        READ TABLE lt_carr_invoice_tm TRANSPORTING NO FIELDS
             WITH KEY tor_id = <fs_inv>-tor_id carrier = <fs_inv>-carrier BINARY SEARCH.
        IF sy-subrc = 0.
          lv_error_rec_cnt = lv_error_rec_cnt + 1.
          <fs_inv>-type        = 'X'.
          <fs_inv>-status      = 'ERROR'.
          <fs_inv>-message     = |{ lcl_log=>strip0( <fs_inv>-zuniqkey ) }-{ lcl_log=>strip0( <fs_inv>-zuinqkey_item ) }:Open Carrier Invoice exists for FO/SCAC Combination.|.
          <fs_inv>-changedby   = sy-uname.
          <fs_inv>-changedon   = sy-datum.
          <fs_inv>-changedtime = sy-uzeit.
          lcl_log=>add( iv_type = 'E' iv_v1 = <fs_inv>-message ).
          lcl_db=>queue( iv_key = <fs_inv>-zuniqkey iv_item = <fs_inv>-zuinqkey_item
                         iv_status = <fs_inv>-status iv_message = <fs_inv>-message ).
        ELSE.
          <fs_inv>-type = 'Y'.
        ENDIF.
      ENDLOOP.
    ENDIF.
  ENDIF.
  PERFORM remove_errors.
  lcl_db=>flush( ).            " before ZTM_FO_STATUS_CHANGE (may COMMIT)

*--- FO keys still to process -------------------------------------------
  CLEAR lt_tor_key.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    APPEND VALUE #( key = <fs_iv>-filename ) TO lt_tor_key.
  ENDLOOP.
  SORT lt_tor_key BY key.
  DELETE ADJACENT DUPLICATES FROM lt_tor_key COMPARING key.

*--- FO execution status: read only FOs already 'In Execution' (03) -------
  DATA lt_tor_ids TYPE SORTED TABLE OF /scmtms/d_torrot-tor_id WITH UNIQUE KEY table_line.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    INSERT CONV /scmtms/d_torrot-tor_id( <fs_iv>-tor_id ) INTO TABLE lt_tor_ids.
  ENDLOOP.
  IF lt_tor_ids IS NOT INITIAL.
    SELECT tor_id
      FROM /scmtms/d_torrot
      INTO TABLE @DATA(lt_torrot_exec)
      FOR ALL ENTRIES IN @lt_tor_ids
      WHERE tor_id    = @lt_tor_ids-table_line
        AND execution = '03'.
    SORT lt_torrot_exec BY tor_id.
  ENDIF.

  SORT lt_ztm_carr_invoice_inv BY zuniqkey zuinqkey_item.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    lcl_log=>add( iv_type = 'S'
                  iv_v1   = |Processing of Invoice File Key { lcl_log=>strip0( <fs_iv>-zuniqkey ) }/{ lcl_log=>strip0( <fs_iv>-zuinqkey_item ) }| ).
    gv_srno = gv_srno + 1.
    lv_fo = lcl_log=>strip0( <fs_iv>-tor_id ).
    lcl_log=>add( iv_type = 'S' iv_v1 = |Freight Order#  { lv_fo } found | ).

    READ TABLE lt_torrot_exec TRANSPORTING NO FIELDS WITH KEY tor_id = <fs_iv>-tor_id BINARY SEARCH.
    IF sy-subrc = 0.
      lcl_log=>add( iv_type = 'S' iv_v1 = | FO# { lv_fo } already in 'In Execution' Status | ).
    ELSE.
      APPEND VALUE #( key = <fs_iv>-filename tor_id = <fs_iv>-tor_id ) TO lt_tor_root_d.
      lcl_log=>add( iv_type = 'S' iv_v1 = |Updating FO# { lv_fo } Execution Status to | iv_v2 = |'In Execution'.| ).
    ENDIF.
  ENDLOOP.
  lcl_log=>flush( ).

  SORT lt_tor_root_d.
  DELETE ADJACENT DUPLICATES FROM lt_tor_root_d COMPARING ALL FIELDS.
  IF lt_tor_root_d IS NOT INITIAL.
    CALL FUNCTION 'ZTM_FO_STATUS_CHANGE'
      EXPORTING
        lt_tor_root_d = lt_tor_root_d
        commit        = p_commit.
  ENDIF.

*--- Document flow (only the relations are needed) ------------------------
*    The old LT_TOR_KEY_VALID loop (relation x doc flow) always ended up
*    equal to LT_TOR_KEY, because every FO key of the invoices was added
*    afterwards anyway. So GET_PARTIES is called with LT_TOR_KEY directly.
  IF lt_tor_key IS NOT INITIAL.
    DATA(lo_doc_flow) = /scmtms/cl_doc_flow_factory=>get_instance( iv_bo_key = /scmtms/if_tor_c=>sc_bo_key ).
    lo_doc_flow->get_doc_flow(
      EXPORTING iv_direction         = 'A'
                iv_node_key          = /scmtms/if_tor_c=>sc_node-root
                it_key               = lt_tor_key
      CHANGING  ct_doc_flow          = lt_doc_flow
                ct_doc_flow_relation = lt_doc_flow_relation ).

    /scmtms/cl_tor_helper_common=>get_parties(
      EXPORTING it_tor_key   = lt_tor_key
      IMPORTING et_tor_party = lt_tor_party ).
  ENDIF.

  LOOP AT lt_tor_party ASSIGNING FIELD-SYMBOL(<fs_party>).
    INSERT VALUE #( parent_key = <fs_party>-parent_key party_uuid = <fs_party>-party_uuid ) INTO TABLE lt_party_idx.
  ENDLOOP.

*--- Posted carrier invoices (ZCIV / 12) of the FOs -------------------------
  DATA lt_src_keys TYPE SORTED TABLE OF /bobf/conf_key WITH UNIQUE KEY table_line.
  LOOP AT lt_doc_flow_relation ASSIGNING FIELD-SYMBOL(<fs_rel>).
    INSERT <fs_rel>-source_key INTO TABLE lt_src_keys.
  ENDLOOP.
  IF lt_src_keys IS NOT INITIAL.
    SELECT bu~title_let AS comb_key,
           sfi~parent_key, sfi~tor_root_key, sfi~consignee_key,
           sfr~db_key, sfr~sfir_id, sfr~sfir_type, sfr~sfir_category, sfr~creation_type, sfr~lifecycle,
           sfr~logsys, sfr~bill_from_party, sfr~tsp_uuid,
           torr~tor_id, torr~db_key AS tor_key, torr~tor_cat, torr~tor_type,
           bu~partner,
           torr~dgo_indicator AS missing_carrier_flg
      FROM /scmtms/d_sf_itm AS sfi
      INNER JOIN /scmtms/d_sf_rot AS sfr  ON sfr~db_key = sfi~parent_key
      INNER JOIN /scmtms/d_torrot AS torr ON torr~db_key = sfi~tor_root_key
      INNER JOIN but000 AS bu             ON bu~partner_guid = sfr~tsp_uuid
      INTO TABLE @DATA(lt_data)
      FOR ALL ENTRIES IN @lt_src_keys
      WHERE torr~db_key    = @lt_src_keys-table_line
        AND sfr~sfir_type  = 'ZCIV'
        AND sfr~lifecycle  = '12'.
  ENDIF.

  DATA: ls_data_miss         LIKE LINE OF lt_data,
        lt_data_fo_miss_carr LIKE STANDARD TABLE OF ls_data_miss,
        lt_data_by_tor       LIKE SORTED TABLE OF ls_data_miss WITH NON-UNIQUE KEY tor_id partner.

  LOOP AT lt_data ASSIGNING FIELD-SYMBOL(<fs_data>).
    CLEAR: <fs_data>-missing_carrier_flg, <fs_data>-comb_key.
    <fs_data>-comb_key = |{ <fs_data>-tor_id }{ <fs_data>-partner }|.
    IF line_exists( lt_party_idx[ parent_key = <fs_data>-tor_key party_uuid = <fs_data>-bill_from_party ] ).
      <fs_data>-missing_carrier_flg = '0'.
    ELSE.
      <fs_data>-missing_carrier_flg = 'X'.
      APPEND <fs_data> TO lt_data_fo_miss_carr.
    ENDIF.
    INSERT <fs_data> INTO TABLE lt_data_by_tor.
  ENDLOOP.

*--- Carrier of the Z table missing on the FO --------------------------------
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    DATA(lv_tor_key) = CONV /bobf/conf_key( <fs_iv>-filename ).
    READ TABLE lt_partner INTO DATA(wa_partner) WITH KEY bp COMPONENTS partner = <fs_iv>-carrier.
    IF sy-subrc = 0
       AND NOT line_exists( lt_party_idx[ parent_key = lv_tor_key party_uuid = wa_partner-partner_guid ] ).
      CLEAR ls_data_miss.
      ls_data_miss-tor_key  = lv_tor_key.
      ls_data_miss-partner  = wa_partner-partner.
      ls_data_miss-tsp_uuid = wa_partner-partner_guid.
      APPEND ls_data_miss TO lt_data_fo_miss_carr.
      " 214643 One invoice BP is added but not reflecting in Charges
      APPEND VALUE #( partner = wa_partner-partner partner_guid = wa_partner-partner_guid ) TO lt_ztm_but000.

      lcl_log=>add( iv_type = 'S'
                    iv_v1   = |Adding Business Partner  { wa_partner-partner  }for FO# |
                    iv_v2   = lcl_log=>strip0( <fs_iv>-tor_id ) ).
    ENDIF.
  ENDLOOP.
  lcl_log=>flush( ).

*--- Add missing carriers to the FOs: one MODIFY + SAVE ----------------------
  SORT lt_data_fo_miss_carr BY tor_key partner tsp_uuid.
  DELETE ADJACENT DUPLICATES FROM lt_data_fo_miss_carr COMPARING tor_key partner tsp_uuid.
  LOOP AT lt_data_fo_miss_carr ASSIGNING FIELD-SYMBOL(<fs_miss>).
    CLEAR: ls_tor_party_d, ct_mod.
    ls_tor_party_d-party_rco      = /scmtms/if_common_c=>c_party_rco-additional_agreement_party.
    ls_tor_party_d-party_id       = <fs_miss>-partner.
    ls_tor_party_d-party_uuid     = <fs_miss>-tsp_uuid.
    ls_tor_party_d-set_by_service = /scmtms/if_common_c=>c_set_by_service-b2b_inbd_comm.
    /scmtms/cl_mod_helper=>mod_create_single(
      EXPORTING is_data        = ls_tor_party_d
                iv_parent_key  = <fs_miss>-tor_key
                iv_root_key    = <fs_miss>-tor_key
                iv_node        = /scmtms/if_tor_c=>sc_node-party
                iv_source_node = /scmtms/if_tor_c=>sc_node-root
                iv_association = /scmtms/if_tor_c=>sc_association-root-party
      CHANGING  ct_mod         = ct_mod ).
    APPEND LINES OF ct_mod TO it_mod.
  ENDLOOP.
  IF it_mod IS NOT INITIAL AND p_commit = 'X'.
    DATA(lo_tmgr)       = /bobf/cl_tra_trans_mgr_factory=>get_transaction_manager( ).
    DATA(mo_srvmgr_tor) = /bobf/cl_tra_serv_mgr_factory=>get_service_manager( /scmtms/if_tor_c=>sc_bo_key ).
    mo_srvmgr_tor->modify( EXPORTING it_modification = it_mod
                           IMPORTING eo_message      = DATA(lo_message) ).
    lo_tmgr->save( IMPORTING eo_message = lo_message ).
  ENDIF.

*--- Per invoice: add charges (qRFC) and create carrier invoice ---------------
  DATA(lo_abap1_n) = NEW zcl_tm_edi_inv_creat_email( ).
  DATA: lv_tor_key_s           TYPE /bobf/s_frw_key,
        lt_t_tordrf            TYPE ztm_tt_tordrf,
        lt_ztm_t_data          TYPE ztm_tt_data,
        et_msg_l               TYPE bal_tt_msg,
        lt_ztm_carr_invoice2   TYPE TABLE OF ztm_carr_invoice,
        lt_trfcqin             TYPE TABLE OF trfcqin,
        lv_st_time             TYPE sy-uzeit,
        lv_st_dt               TYPE sy-datum,
        lv_en_dt               TYPE sy-datum,
        lv_en_time             TYPE sy-uzeit.
  DATA lt_tordrf_by_tor TYPE SORTED TABLE OF ty_tordrf WITH NON-UNIQUE KEY tor_id.

  " FO references grouped by TOR_ID once (was LOOP WHERE per invoice)
  LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
    INSERT <fs_tordrf> INTO TABLE lt_tordrf_by_tor.
  ENDLOOP.

  lv_st_dt   = sy-datum.
  lv_st_time = sy-uzeit.

  SORT lt_ztm_carr_invoice_inv BY zuniqkey zuinqkey_item.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv> WHERE type = 'X'.
    CLEAR: lt_ztm_carr_invoice2, lt_t_tordrf, lt_ztm_t_data.
    lv_tor_key_s-key = <fs_iv>-filename.

    APPEND VALUE #( qname = |ZFO_{ lcl_log=>strip0( <fs_iv>-tor_id ) }| ) TO lt_trfcqin.
    APPEND <fs_iv> TO lt_ztm_carr_invoice2.

    LOOP AT lt_data_by_tor ASSIGNING <fs_data>
         WHERE tor_id = <fs_iv>-tor_id AND partner = <fs_iv>-carrier.
      APPEND <fs_data> TO lt_ztm_t_data.
    ENDLOOP.
    LOOP AT lt_tordrf_by_tor ASSIGNING <fs_tordrf> WHERE tor_id = <fs_iv>-tor_id.
      APPEND <fs_tordrf> TO lt_t_tordrf.
    ENDLOOP.

    CALL FUNCTION 'ZTM_ADD_CHARGES_TO_FO_QRF'
      EXPORTING
        is_tor_key          = lv_tor_key_s
        it_t_tordrf         = lt_t_tordrf
        is_ztm_carr_invoice = <fs_iv>
        it_ztm_t_data       = lt_ztm_t_data
        p_commit            = p_commit
      TABLES
        t_msg_l             = et_msg_l.
    LOOP AT et_msg_l INTO wa_msg_ls.
      PERFORM app_log_add_msg USING c_probclass_very_high.
    ENDLOOP.
    CLEAR et_msg_l.

    lo_abap1_n->create_carrier_invoice_new3(
      EXPORTING iv_commit                  = p_commit
                lt_ztm_carr_invoice        = lt_ztm_carr_invoice2
                lt_ztm_but000              = lt_ztm_but000
      IMPORTING et_message                 = DATA(et_message1_n)
                et_ztm_carr_invoice        = DATA(et_ztm_carr_invoice2_n)
                mt_caiv_root_k             = DATA(mt_caiv_root_k2_n)
                et_ztm_carrier_invoice_alv = DATA(lt_ztm_carrier_invoice_alv_n) ).

    LOOP AT lt_ztm_carrier_invoice_alv_n ASSIGNING FIELD-SYMBOL(<fs_alv>) WHERE status = 'CARRIER'.
      lcl_log=>add( iv_type = 'S' iv_v1 = <fs_alv>-message ).
    ENDLOOP.
    CLEAR: lt_ztm_carrier_invoice_alv_n, mt_caiv_root_k2_n, et_ztm_carr_invoice2_n, et_message1_n.
  ENDLOOP.
  lcl_log=>flush( ).

  IF p_commit IS NOT INITIAL.
    PERFORM app_log_save.
    CALL FUNCTION 'BAPI_TRANSACTION_COMMIT'.
    IF lv_error_rec_cnt > 0.
      WRITE: / |Total Number of document Errored =  { lv_error_rec_cnt }|.
    ENDIF.
  ENDIF.

*--- Wait for the qRFC queues, then mail the ones still stuck -----------------
  lv_en_dt   = sy-datum.
  lv_en_time = sy-uzeit.
  IF lt_trfcqin IS NOT INITIAL.
    SORT lt_trfcqin BY qname.
    DELETE ADJACENT DUPLICATES FROM lt_trfcqin COMPARING qname.   " one queue per FO
    DATA: v_cnt_n      TYPE i,
          lt_trfcqin_1 TYPE TABLE OF trfcqin.
    DO v_qrf_do TIMES.
      v_cnt_n = v_cnt_n + 1.
      CLEAR lt_trfcqin_1.
      SELECT * FROM trfcqin
        INTO TABLE @lt_trfcqin_1
        FOR ALL ENTRIES IN @lt_trfcqin
        WHERE qname = @lt_trfcqin-qname
          AND ( qrfcdatum BETWEEN @lv_st_dt   AND @lv_en_dt )
          AND ( qrfcuzeit BETWEEN @lv_st_time AND @lv_en_time ).
      IF sy-subrc = 0.
        WAIT UP TO v_qrf_delay_time SECONDS.
      ELSE.
        EXIT.
      ENDIF.
    ENDDO.
    IF v_cnt_n =< v_qrf_do AND lt_trfcqin_1 IS NOT INITIAL.
      NEW zcl_tm_edi_inv_creat_email( )->send_email_qrfc_name(
        iv_commit  = p_commit
        it_trfcqin = lt_trfcqin_1 ).
    ENDIF.
  ENDIF.
  " (Removed: everything after the former 'CHECK 1 = 2.' was unreachable.)

*----------------------------------------------------------------------*
* Remove rows set to TYPE = 'X' / STATUS = 'ERROR' from both tables
*----------------------------------------------------------------------*
FORM remove_errors.
  CLEAR lt_err_keys.
  LOOP AT lt_ztm_carr_invoice ASSIGNING FIELD-SYMBOL(<ls_row>) WHERE type = 'X' AND status = 'ERROR'.
    INSERT VALUE #( zuniqkey = <ls_row>-zuniqkey zuinqkey_item = <ls_row>-zuinqkey_item ) INTO TABLE lt_err_keys.
  ENDLOOP.
  CHECK lt_err_keys IS NOT INITIAL.
  DELETE lt_ztm_carr_invoice WHERE type = 'X' AND status = 'ERROR'.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <ls_row>.
    IF line_exists( lt_err_keys[ zuniqkey = <ls_row>-zuniqkey zuinqkey_item = <ls_row>-zuinqkey_item ] ).
      DELETE lt_ztm_carr_invoice_inv.
    ENDIF.
  ENDLOOP.
ENDFORM.

*----------------------------------------------------------------------*
* Local class implementations
*----------------------------------------------------------------------*
CLASS lcl_db IMPLEMENTATION.
  METHOD queue.
    " Build the update row from the full DB image, so UPDATE ... FROM TABLE
    " changes only STATUS / MESSAGE / CHANGED* (/ TOR_ID) and keeps all
    " other columns.
    ASSIGN mt_orig[ zuniqkey = iv_key zuinqkey_item = iv_item ] TO FIELD-SYMBOL(<ls_orig>).
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.
    <ls_orig>-status      = iv_status.
    <ls_orig>-message     = iv_message.
    <ls_orig>-changedby   = sy-uname.
    <ls_orig>-changedon   = sy-datum.
    <ls_orig>-changedtime = sy-uzeit.
    IF iv_set_tor = abap_true.
      <ls_orig>-tor_id = iv_tor_id.
    ENDIF.
    MODIFY TABLE mt_upd FROM <ls_orig>.             " last change wins
    IF sy-subrc <> 0.
      INSERT <ls_orig> INTO TABLE mt_upd.
    ENDIF.
  ENDMETHOD.

  METHOD flush.
    IF mt_upd IS INITIAL.
      RETURN.
    ENDIF.
    UPDATE ztm_carr_invoice FROM TABLE @mt_upd.
    CLEAR mt_upd.
  ENDMETHOD.
ENDCLASS.

CLASS lcl_log IMPLEMENTATION.
  METHOD add.
    APPEND VALUE #( msgty = iv_type msgid = 'DUMMY' msgno = '000'
                    msgv1 = iv_v1 msgv2 = iv_v2 ) TO lt_msg_l.
  ENDMETHOD.

  METHOD flush.
    LOOP AT lt_msg_l INTO wa_msg_ls.
      PERFORM app_log_add_msg USING c_probclass_very_high.
    ENDLOOP.
    CLEAR: lt_msg_l, wa_msg_ls.
  ENDMETHOD.

  METHOD strip0.
    rv_val = iv_val.
    SHIFT rv_val LEFT DELETING LEADING '0'.
  ENDMETHOD.
ENDCLASS.

INCLUDE ztm_fo_create_carr_invoice_f01.
