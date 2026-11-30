*&---------------------------------------------------------------------*
*& Report ZTM_FO_CREATE_CARR_INVOICE_TST
*&---------------------------------------------------------------------*
*& Performance rework (90133 TM1 - Top 10 background jobs).
*& CLASSIC (ECC-compatible) ABAP syntax: no inline declarations, no
*& constructor expressions (VALUE/CONV/REDUCE/NEW), no table
*& expressions / line_exists, no string templates, no secondary table
*& keys, classic Open SQL (no @, no comma lists). Targets NetWeaver
*& 7.0x and higher.
*&
*& Business logic is unchanged except where a comment says "FIX".
*& Main changes (details in README.md next to this file):
*&  - No nested LOOP ... WHERE on standard tables: single-pass group
*&    processing, sorted/hashed tables, BINARY SEARCH everywhere.
*&  - Row-by-row UPDATE ztm_carr_invoice replaced by one array UPDATE
*&    per stage (lcl_db). Update rows are built from the full DB image,
*&    so no column is blanked (FIX: the earlier 90133 array UPDATE wrote
*&    initial values into every column it did not fill).
*&  - FOR ALL ENTRIES driver tables de-duplicated; narrow field lists.
*&  - Removed DB reads and loops whose results were never used, and the
*&    unreachable block after CHECK 1 = 2.
*&---------------------------------------------------------------------*
REPORT ztm_fo_create_carr_invoice_tst.

TYPE-POOLS: abap.

*----------------------------------------------------------------------*
* Types
*----------------------------------------------------------------------*
TYPES: rng_btd_tco_po TYPE RANGE OF /scmtms/btd_type_code,
       rng_tor_cat    TYPE RANGE OF /scmtms/tor_category,
       rng_tor_type   TYPE RANGE OF /scmtms/tor_type,
       rng_lifecycle  TYPE RANGE OF /scmtms/sfir_lc_status,
       rng_status     TYPE RANGE OF ztm_de_status.

TYPES: BEGIN OF gty_s_doc_flow_relation,
         source_key TYPE /bobf/conf_key,
         target_key TYPE /bobf/conf_key,
         relshp     TYPE /scmtms/doc_flow_relshp,
       END OF gty_s_doc_flow_relation.
TYPES: gty_ts_doc_flow_relation TYPE SORTED TABLE OF gty_s_doc_flow_relation
         WITH NON-UNIQUE KEY source_key target_key.

TYPES: tt_carr_invoice TYPE STANDARD TABLE OF ztm_carr_invoice WITH DEFAULT KEY.

TYPES: BEGIN OF ty_inv_key,
         zuniqkey      TYPE ztm_carr_invoice-zuniqkey,
         zuinqkey_item TYPE ztm_carr_invoice-zuinqkey_item,
       END OF ty_inv_key.
TYPES: tt_inv_key TYPE HASHED TABLE OF ty_inv_key WITH UNIQUE KEY zuniqkey zuinqkey_item.

* Same component order/types as the original inline SELECT result,
* because rows are appended to ZTM_TT_TORDRF.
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
       END OF ty_tordrf.
TYPES: tt_tordrf TYPE STANDARD TABLE OF ty_tordrf WITH DEFAULT KEY.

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
       END OF ty_dtr.
TYPES: tt_dtr TYPE STANDARD TABLE OF ty_dtr WITH DEFAULT KEY.

TYPES: BEGIN OF ty_dtr_trq,
         trq_id   TYPE /scmtms/d_trqrot-trq_id,
         trq_type TYPE /scmtms/d_trqrot-trq_type,
       END OF ty_dtr_trq.

TYPES: BEGIN OF ty_partner,
         partner      TYPE but000-partner,
         partner_guid TYPE but000-partner_guid,
         idnumber     TYPE but0id-idnumber,
       END OF ty_partner.

TYPES: BEGIN OF ty_dup,
         carrier         TYPE ztm_carr_invoice-carrier,
         zzcarier_ref_no TYPE ztm_carr_invoice-zzcarier_ref_no,
         carr_invoice    TYPE ztm_carr_invoice-carr_invoice,
       END OF ty_dup.

TYPES: BEGIN OF ty_car_ref,
         carrier         TYPE ztm_carr_invoice-carrier,
         zzcarier_ref_no TYPE ztm_carr_invoice-zzcarier_ref_no,
       END OF ty_car_ref.

TYPES: BEGIN OF ty_car_tor,
         carrier TYPE ztm_carr_invoice-carrier,
         tor_id  TYPE ztm_carr_invoice-tor_id,
       END OF ty_car_tor.

TYPES: BEGIN OF ty_carr_inv_tm,
         carrier      TYPE ztm_carr_invoice-carrier,
         tor_id       TYPE ztm_carr_invoice-tor_id,
         carr_invoice TYPE ztm_carr_invoice-carr_invoice,
         del_flg      TYPE ztm_carr_invoice-type,
       END OF ty_carr_inv_tm.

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

TYPES: BEGIN OF ty_bol,
         parent_key TYPE /scmtms/d_tordrf-parent_key,
         btd_id     TYPE /scmtms/d_tordrf-btd_id,
       END OF ty_bol.

TYPES: BEGIN OF ty_sfir,
         sfir_id TYPE /scmtms/d_sf_rot-sfir_id,
       END OF ty_sfir.

TYPES: BEGIN OF ty_tor_exec,
         tor_id TYPE /scmtms/d_torrot-tor_id,
       END OF ty_tor_exec.

* Same component order/types as the original inline SELECT result,
* because rows are appended to ZTM_TT_DATA.
TYPES: BEGIN OF ty_data,
         comb_key            TYPE but000-title_let,
         parent_key          TYPE /scmtms/d_sf_itm-parent_key,
         tor_root_key        TYPE /scmtms/d_sf_itm-tor_root_key,
         consignee_key       TYPE /scmtms/d_sf_itm-consignee_key,
         db_key              TYPE /scmtms/d_sf_rot-db_key,
         sfir_id             TYPE /scmtms/d_sf_rot-sfir_id,
         sfir_type           TYPE /scmtms/d_sf_rot-sfir_type,
         sfir_category       TYPE /scmtms/d_sf_rot-sfir_category,
         creation_type       TYPE /scmtms/d_sf_rot-creation_type,
         lifecycle           TYPE /scmtms/d_sf_rot-lifecycle,
         logsys              TYPE /scmtms/d_sf_rot-logsys,
         bill_from_party     TYPE /scmtms/d_sf_rot-bill_from_party,
         tsp_uuid            TYPE /scmtms/d_sf_rot-tsp_uuid,
         tor_id              TYPE /scmtms/d_torrot-tor_id,
         tor_key             TYPE /scmtms/d_torrot-db_key,
         tor_cat             TYPE /scmtms/d_torrot-tor_cat,
         tor_type            TYPE /scmtms/d_torrot-tor_type,
         partner             TYPE but000-partner,
         missing_carrier_flg TYPE /scmtms/d_torrot-dgo_indicator,
       END OF ty_data.
TYPES: tt_data TYPE STANDARD TABLE OF ty_data WITH DEFAULT KEY.

* VERIFY: must be compatible with exporting parameter
* ET_ZTM_CARRIER_INVOICE_ALV of ZCL_TM_EDI_INV_CREAT_EMAIL->CREATE_CARRIER_INVOICE_NEW3
* (check in SE24; if it is typed with a DDIC table type, use that type here).
TYPES: tt_carrier_invoice_alv TYPE STANDARD TABLE OF ztm_s_carrier_invoice_alv WITH DEFAULT KEY.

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
DATA: gt_zbc_const_maint TYPE zbc_const_maint_tt,
      wa_zbc             LIKE LINE OF gt_zbc_const_maint.

DATA: lt_ztm_carr_invoice     TYPE tt_carr_invoice,
      lt_ztm_carr_invoice_inv TYPE tt_carr_invoice,
      lt_ztm_carr_invoice_eml TYPE tt_carr_invoice,
      lt_ztm_carr_invoice2    TYPE tt_carr_invoice,
      lt_inv_h                TYPE HASHED TABLE OF ztm_carr_invoice
                                WITH UNIQUE KEY zuniqkey zuinqkey_item,
      ls_inv                  TYPE ztm_carr_invoice,
      lt_d_tordrf             TYPE tt_tordrf,
      lt_d_tordrf1            TYPE tt_tordrf,
      lt_d_tordrf2            TYPE tt_tordrf,
      lt_tordrf_by_tor        TYPE SORTED TABLE OF ty_tordrf WITH NON-UNIQUE KEY tor_id,
      ls_d_tordrf             TYPE ty_tordrf,
      lt_btd_cnt              TYPE HASHED TABLE OF ty_btd_cnt WITH UNIQUE KEY btd_id,
      ls_btd_cnt              TYPE ty_btd_cnt,
      lt_d_tordrf_bol         TYPE STANDARD TABLE OF ty_bol,
      ls_bol                  TYPE ty_bol,
      lt_fo_parent            TYPE SORTED TABLE OF /scmtms/d_tordrf-parent_key WITH UNIQUE KEY table_line,
      lt_dtr_tmp              TYPE tt_dtr,
      lt_dtr                  TYPE tt_dtr,
      ls_dtr                  TYPE ty_dtr,
      lt_dtr_parent           TYPE SORTED TABLE OF /scmtms/d_tordrf-parent_key WITH UNIQUE KEY table_line,
      lt_trq_ids              TYPE SORTED TABLE OF /scmtms/d_torrot-tor_id WITH UNIQUE KEY table_line,
      lt_dtr_trq              TYPE STANDARD TABLE OF ty_dtr_trq,   " STABLE sorted by trq_id
      lt_dtr_trq2             TYPE STANDARD TABLE OF ty_dtr_trq,   " sorted by trq_id trq_type
      ls_dtr_trq              TYPE ty_dtr_trq,
      lt_partner              TYPE SORTED TABLE OF ty_partner WITH NON-UNIQUE KEY partner,
      ls_partner              TYPE ty_partner,
      lt_scac                 TYPE SORTED TABLE OF bu_id_number WITH UNIQUE KEY table_line,
      lv_scac                 TYPE bu_id_number,
      lt_car_ref              TYPE SORTED TABLE OF ty_car_ref WITH UNIQUE KEY carrier zzcarier_ref_no,
      ls_car_ref              TYPE ty_car_ref,
      lt_dup                  TYPE STANDARD TABLE OF ty_dup,
      ls_dup                  TYPE ty_dup,
      lt_car_tor              TYPE SORTED TABLE OF ty_car_tor WITH UNIQUE KEY carrier tor_id,
      ls_car_tor              TYPE ty_car_tor,
      lt_carr_invoice_tm      TYPE STANDARD TABLE OF ty_carr_inv_tm,
      lt_sfir_ids             TYPE SORTED TABLE OF ztm_carr_invoice-carr_invoice WITH UNIQUE KEY table_line,
      lt_sf_det               TYPE STANDARD TABLE OF ty_sfir,
      lt_tor_ids              TYPE SORTED TABLE OF /scmtms/d_torrot-tor_id WITH UNIQUE KEY table_line,
      lv_tor_id_db            TYPE /scmtms/d_torrot-tor_id,
      lt_torrot_exec          TYPE STANDARD TABLE OF ty_tor_exec,
      lt_po_keys              TYPE SORTED TABLE OF /scmtms/btd_id WITH UNIQUE KEY table_line,
      lt_po_inv               TYPE SORTED TABLE OF ty_po_inv WITH NON-UNIQUE KEY btd_id1,
      ls_po_inv               TYPE ty_po_inv,
      lt_old_fo               TYPE HASHED TABLE OF ty_old_fo WITH UNIQUE KEY zuniqkey zuinqkey_item,
      ls_old_fo               TYPE ty_old_fo,
      lt_old_btd              TYPE HASHED TABLE OF /scmtms/d_tordrf-btd_id WITH UNIQUE KEY table_line,
      lt_err_keys             TYPE tt_inv_key,
      lt_doc_flow             TYPE /scmtms/t_doc_flow,
      lt_doc_flow_relation    TYPE gty_ts_doc_flow_relation,
      lo_doc_flow             TYPE REF TO object,
      lt_src_keys             TYPE SORTED TABLE OF /bobf/conf_key WITH UNIQUE KEY table_line,
      lt_tor_key              TYPE /bobf/t_frw_key,
      ls_tor_key              TYPE /bobf/s_frw_key,
      lt_tor_party            TYPE /scmtms/t_tor_party_k,
      lt_party_idx            TYPE HASHED TABLE OF ty_party_key WITH UNIQUE KEY parent_key party_uuid,
      ls_party_key            TYPE ty_party_key,
      lt_data                 TYPE tt_data,
      lt_data_by_tor          TYPE SORTED TABLE OF ty_data WITH NON-UNIQUE KEY tor_id partner,
      lt_data_fo_miss_carr    TYPE tt_data,
      ls_data_miss            TYPE ty_data,
      lt_tor_root_d           TYPE ztm_tt_tor_key,
      ls_tor_root_d           TYPE ztm_s_tor_key,
      lt_ztm_but000           TYPE ztm_tt_but000,
      ls_ztm_but000           TYPE ztm_s_but000,
      it_mod                  TYPE /bobf/t_frw_modification,
      ct_mod                  TYPE /bobf/t_frw_modification,
      ls_tor_party_d          TYPE /scmtms/s_tor_party_k,
      lo_tmgr                 TYPE REF TO /bobf/if_tra_transaction_mgr,
      lo_srvmgr_tor           TYPE REF TO /bobf/if_tra_service_manager,
      lo_message              TYPE REF TO /bobf/if_frw_message,
      lo_abap1_n              TYPE REF TO zcl_tm_edi_inv_creat_email,
      lo_mail                 TYPE REF TO zcl_tm_edi_inv_creat_email,
      lt_inv_alv              TYPE tt_carrier_invoice_alv,
      lv_tor_key_s            TYPE /bobf/s_frw_key,
      lt_t_tordrf             TYPE ztm_tt_tordrf,
      lt_ztm_t_data           TYPE ztm_tt_data,
      et_msg_l                TYPE bal_tt_msg,
      lt_trfcqin              TYPE STANDARD TABLE OF trfcqin,
      lt_trfcqin_1            TYPE STANDARD TABLE OF trfcqin,
      ls_trfcqin              TYPE trfcqin,
      lv_st_time              TYPE sy-uzeit,
      lv_st_dt                TYPE sy-datum,
      lv_en_dt                TYPE sy-datum,
      lv_en_time              TYPE sy-uzeit,
      v_cnt_n                 TYPE i.

DATA: lt_const_btd_tco_po   TYPE rng_btd_tco_po,
      ls_const_btd_tco_po   LIKE LINE OF lt_const_btd_tco_po,
      lt_const_lifecycle    TYPE rng_lifecycle,
      ls_const_lifecycle    LIKE LINE OF lt_const_lifecycle,
      lt_const_tor_cat      TYPE rng_tor_cat,
      ls_const_tor_cat      LIKE LINE OF lt_const_tor_cat,
      lt_const_tor_type     TYPE rng_tor_type,
      lt_const_tor_type_old TYPE rng_tor_type,
      ls_const_tor_type     LIKE LINE OF lt_const_tor_type,
      lt_const_status       TYPE rng_status,
      ls_const_status       LIKE LINE OF lt_const_status.

DATA: lv_po            TYPE /scmtms/btd_id,
      lv_po_src        TYPE ztm_carr_invoice-po,
      lv_btd_alpha     TYPE /scmtms/d_tordrf-btd_id,
      lv_tor           TYPE /scmtms/trq_id,
      lv_tor_key       TYPE /bobf/conf_key,
      lv_msg           TYPE string,
      lv_s1            TYPE string,
      lv_s2            TYPE string,
      lv_fo            TYPE string,
      lv_lines         TYPE i,
      lv_cnt_new       TYPE i,
      lv_cnt_err       TYPE i,
      lv_cnt_prk       TYPE i,
      lv_max_rec       TYPE i,
      lv_cut_from      TYPE i,
      lv_tabix         TYPE sy-tabix,
      lv_dtr_ok        TYPE abap_bool,
      lv_grp_started   TYPE abap_bool,
      lv_grp_carrier   TYPE ztm_carr_invoice-carrier,
      lv_grp_po        TYPE ztm_carr_invoice-po,
      lv_grp_tor       TYPE ztm_carr_invoice-tor_id,
      v_cnt            TYPE i,
      v_qrf_delay_time TYPE i,
      v_qrf_do         TYPE i.

FIELD-SYMBOLS: <fs_inv>     TYPE ztm_carr_invoice,
               <fs_iv>      TYPE ztm_carr_invoice,
               <fs_ih>      TYPE ztm_carr_invoice,
               <fs_eml>     TYPE ztm_carr_invoice,
               <fs_tordrf>  TYPE ty_tordrf,
               <fs_d1>      TYPE ty_tordrf,
               <fs_cnt>     TYPE ty_btd_cnt,
               <fs_po_inv>  TYPE ty_po_inv,
               <fs_old>     TYPE ty_old_fo,
               <fs_dtr>     TYPE ty_dtr,
               <fs_dtr_tmp> TYPE ty_dtr,
               <fs_tm>      TYPE ty_carr_inv_tm,
               <fs_rel>     TYPE gty_s_doc_flow_relation,
               <fs_party>   TYPE /scmtms/s_tor_party_k,
               <fs_data>    TYPE ty_data,
               <fs_miss>    TYPE ty_data,
               <fs_alv>     TYPE ztm_s_carrier_invoice_alv.

* Application log objects (used by include ZTM_FO_CREATE_CARR_INVOICE_F01)
DATA: wa_log_gs TYPE bal_s_log,
      wa_handle TYPE balloghndl,
      msg_ls    TYPE bal_s_msg,
      wa_msg_ls TYPE bal_s_msg,
      lt_msg_l  TYPE bal_tt_msg.
DATA: handle_lt TYPE bal_t_logh.
DATA: gv_srno TYPE i.
DATA: l_s_mdef TYPE bal_s_mdef.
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
    " Full DB image of every selected row; update rows are built from it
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
      RETURNING value(rv_val) TYPE string.
ENDCLASS.

*----------------------------------------------------------------------*
* START-OF-SELECTION
*----------------------------------------------------------------------*
START-OF-SELECTION.

  PERFORM app_log_create.

*--- Constants: one pass instead of six loops ---------------------------
  SELECT name scope line sign optio low high
    FROM zbc_const_maint
    INTO CORRESPONDING FIELDS OF TABLE gt_zbc_const_maint
    WHERE scope   =  c_scope
      AND date_fr LE sy-datum
      AND date_to GE sy-datum
      AND active  =  'X'.

  LOOP AT gt_zbc_const_maint INTO wa_zbc.
    CASE wa_zbc-name.
      WHEN 'BTD_TCO_PO'.
        ls_const_btd_tco_po-sign   = wa_zbc-sign.
        ls_const_btd_tco_po-option = wa_zbc-optio.
        ls_const_btd_tco_po-low    = wa_zbc-low.
        ls_const_btd_tco_po-high   = wa_zbc-high.
        APPEND ls_const_btd_tco_po TO lt_const_btd_tco_po.
      WHEN 'INV_STATUS'.
        ls_const_lifecycle-sign   = wa_zbc-sign.
        ls_const_lifecycle-option = wa_zbc-optio.
        ls_const_lifecycle-low    = wa_zbc-low.
        ls_const_lifecycle-high   = wa_zbc-high.
        APPEND ls_const_lifecycle TO lt_const_lifecycle.
      WHEN 'TOR_CAT'.
        ls_const_tor_cat-sign   = wa_zbc-sign.
        ls_const_tor_cat-option = wa_zbc-optio.
        ls_const_tor_cat-low    = wa_zbc-low.
        ls_const_tor_cat-high   = wa_zbc-high.
        APPEND ls_const_tor_cat TO lt_const_tor_cat.
      WHEN 'EXC_STATUS'.
        ls_const_status-sign   = wa_zbc-sign.
        ls_const_status-option = wa_zbc-optio.
        ls_const_status-low    = wa_zbc-low.
        ls_const_status-high   = wa_zbc-high.
        APPEND ls_const_status TO lt_const_status.
      WHEN 'TOR_TYPE' OR 'TOR_TYPE_OLD'.
        ls_const_tor_type-sign   = wa_zbc-sign.
        ls_const_tor_type-option = wa_zbc-optio.
        ls_const_tor_type-low    = wa_zbc-low.
        ls_const_tor_type-high   = wa_zbc-high.
        IF wa_zbc-name = 'TOR_TYPE'.
          APPEND ls_const_tor_type TO lt_const_tor_type.
        ELSE.
          APPEND ls_const_tor_type TO lt_const_tor_type_old.
        ENDIF.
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
    INTO TABLE lt_ztm_carr_invoice
    WHERE zuniqkey      IN s_zukey
      AND zuinqkey_item IN s_zuitm
      AND filename      IN s_file
      AND createdon     IN s_cr_dat
      AND createdby     IN s_cr_by
      AND createdtime   IN s_cr_tim
      AND inv_typ       =  space        " only Freight Invoices through TM
      AND status        IN s_status
      AND fb60_flag     =  space        " Defect 179
      AND status NOT IN lt_const_status.

  " 189448: limit number of records processed
  IF s_recpro[] IS NOT INITIAL.
    SORT lt_ztm_carr_invoice BY zuniqkey zuinqkey_item.
    READ TABLE s_recpro INDEX 1.
    lv_max_rec = s_recpro-low.
    DESCRIBE TABLE lt_ztm_carr_invoice LINES lv_lines.
    IF lv_lines > lv_max_rec.
      lv_cut_from = lv_max_rec + 1.
      DELETE lt_ztm_carr_invoice FROM lv_cut_from.
    ENDIF.
  ENDIF.

  DELETE lt_ztm_carr_invoice WHERE carr_scac IS INITIAL.

  " Full DB image for the array updates
  LOOP AT lt_ztm_carr_invoice INTO ls_inv.
    INSERT ls_inv INTO TABLE lcl_db=>mt_orig.
  ENDLOOP.

*--- Check: carrier invoice already created (status CARRIER) -------------
  IF lt_ztm_carr_invoice IS NOT INITIAL.
    " Spool counts (one pass, no table copies)
    LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
      CASE <fs_inv>-status.
        WHEN 'NEW'.    lv_cnt_new = lv_cnt_new + 1.
        WHEN 'ERROR'.  lv_cnt_err = lv_cnt_err + 1.
        WHEN 'PARKED'. lv_cnt_prk = lv_cnt_prk + 1.
      ENDCASE.
    ENDLOOP.
    DESCRIBE TABLE lt_ztm_carr_invoice LINES lv_lines.
    PERFORM write_count USING 'Total Number of Records to process =' lv_lines.
    IF lv_cnt_new > 0.
      PERFORM write_count USING 'Total Number of Records to process with status NEW =' lv_cnt_new.
    ENDIF.
    IF lv_cnt_err > 0.
      PERFORM write_count USING 'Total Number of Records to process with status ERROR =' lv_cnt_err.
    ENDIF.
    IF lv_cnt_prk > 0.
      PERFORM write_count USING 'Total Number of Records to process with status PARKED =' lv_cnt_prk.
    ENDIF.

    " Distinct driver, only the 3 columns needed (was SELECT * with duplicates)
    LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
      ls_car_ref-carrier         = <fs_inv>-carrier.
      ls_car_ref-zzcarier_ref_no = <fs_inv>-zzcarier_ref_no.
      INSERT ls_car_ref INTO TABLE lt_car_ref.
    ENDLOOP.

    SELECT carrier zzcarier_ref_no carr_invoice
      FROM ztm_carr_invoice
      INTO TABLE lt_dup
      FOR ALL ENTRIES IN lt_car_ref
      WHERE carrier         = lt_car_ref-carrier
        AND zzcarier_ref_no = lt_car_ref-zzcarier_ref_no
        AND status          = 'CARRIER'
        AND inv_typ         = space
        AND fb60_flag       = space
        AND carr_invoice    <> space.
    IF sy-subrc = 0.
      SORT lt_dup BY carrier zzcarier_ref_no.
      LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
        CLEAR <fs_inv>-type.
        READ TABLE lt_dup INTO ls_dup
             WITH KEY carrier         = <fs_inv>-carrier
                      zzcarier_ref_no = <fs_inv>-zzcarier_ref_no
             BINARY SEARCH.
        IF sy-subrc = 0.
          lv_error_rec_cnt = lv_error_rec_cnt + 1.
          lv_s1 = lcl_log=>strip0( ls_dup-carr_invoice ).
          CONCATENATE 'Duplicate Carrier Invoice:' lv_s1 INTO lv_msg SEPARATED BY space.
          PERFORM set_error USING 'ERROR' lv_msg CHANGING <fs_inv>.
        ELSE.
          <fs_inv>-type = 'Y'.
        ENDIF.
      ENDLOOP.
      CALL METHOD lcl_db=>flush.
      DELETE lt_ztm_carr_invoice WHERE type = 'X' AND status = 'ERROR'.
    ENDIF.
  ENDIF.

*--- Check: multiple invoices for Carrier / PO (keep latest) -------------
*    Single pass over a table sorted by group + newest first
*    (was: nested LOOP ... WHERE, O(n^2))
  SORT lt_ztm_carr_invoice BY carrier po createdon DESCENDING createdtime DESCENDING.
  CLEAR: lv_grp_carrier, lv_grp_po, lv_grp_started.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    IF lv_grp_started = abap_true
       AND <fs_inv>-carrier = lv_grp_carrier
       AND <fs_inv>-po      = lv_grp_po.
      lv_error_rec_cnt = lv_error_rec_cnt + 1.
      lv_msg = 'Multiple Invoices for Carrier / FO Combination. Process Later.'.
      PERFORM set_error USING 'ERROR' lv_msg CHANGING <fs_inv>.
    ELSE.
      <fs_inv>-type  = 'Y'.
      lv_grp_carrier = <fs_inv>-carrier.
      lv_grp_po      = <fs_inv>-po.
      lv_grp_started = abap_true.
    ENDIF.
  ENDLOOP.
  CALL METHOD lcl_db=>flush.
  CALL METHOD lcl_log=>flush.

  DELETE lt_ztm_carr_invoice WHERE type = 'X' AND status = 'ERROR'.

  IF lv_error_rec_cnt > 0 AND lt_ztm_carr_invoice IS INITIAL.
    PERFORM write_count USING 'Total Number of Invoices processed with Status Error =' lv_error_rec_cnt.
  ENDIF.

*--- Business partners by SCAC ------------------------------------------
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    lv_scac = <fs_inv>-carr_scac.
    INSERT lv_scac INTO TABLE lt_scac.
  ENDLOOP.
  IF lt_scac IS NOT INITIAL.
    SELECT a~partner a~partner_guid b~idnumber
      FROM but000 AS a
      INNER JOIN but0id AS b ON a~partner = b~partner
      INTO TABLE lt_partner
      FOR ALL ENTRIES IN lt_scac
      WHERE b~type     = 'BUP006'
        AND b~idnumber = lt_scac-table_line.
  ENDIF.

*--- Freight orders per PO ----------------------------------------------
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    PERFORM alpha_in USING <fs_inv>-po CHANGING lv_po_src.
    lv_po = lv_po_src.
    INSERT lv_po INTO TABLE lt_po_keys.
    ls_po_inv-btd_id1       = lv_po.
    ls_po_inv-zuniqkey      = <fs_inv>-zuniqkey.
    ls_po_inv-zuinqkey_item = <fs_inv>-zuinqkey_item.
    INSERT ls_po_inv INTO TABLE lt_po_inv.
  ENDLOOP.

  IF lt_po_keys IS NOT INITIAL.
    SELECT d~btd_id r~db_key r~tor_id r~tor_cat r~tor_type r~bl_number
           r~tsp r~tspid d~parent_key d~btd_tco
      FROM /scmtms/d_torrot AS r
      INNER JOIN /scmtms/d_tordrf AS d ON r~db_key = d~parent_key
      INTO CORRESPONDING FIELDS OF TABLE lt_d_tordrf
      FOR ALL ENTRIES IN lt_po_keys
      WHERE d~btd_tco  IN lt_const_btd_tco_po
        AND d~btd_id   =  lt_po_keys-table_line
        AND r~tor_cat  IN lt_const_tor_cat
        AND r~tor_type IN lt_const_tor_type
        AND ( r~lifecycle = '02' OR r~lifecycle = '01' ).

    "--- EDI Document 164199: pre-TM-optimization FO types -> EDI-R -------
    " Note: as before, an empty TOR_TYPE_OLD range matches every FO.
    LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf> WHERE tor_type IN lt_const_tor_type_old.
      LOOP AT lt_po_inv ASSIGNING <fs_po_inv> WHERE btd_id1 = <fs_tordrf>-btd_id.
        READ TABLE lt_old_fo ASSIGNING <fs_old>
             WITH TABLE KEY zuniqkey      = <fs_po_inv>-zuniqkey
                            zuinqkey_item = <fs_po_inv>-zuinqkey_item.
        IF sy-subrc = 0.
          <fs_old>-tor_id = <fs_tordrf>-tor_id.        " last one wins, as before
        ELSE.
          ls_old_fo-zuniqkey      = <fs_po_inv>-zuniqkey.
          ls_old_fo-zuinqkey_item = <fs_po_inv>-zuinqkey_item.
          ls_old_fo-tor_id        = <fs_tordrf>-tor_id.
          INSERT ls_old_fo INTO TABLE lt_old_fo.
        ENDIF.
        INSERT <fs_tordrf>-btd_id INTO TABLE lt_old_btd.
      ENDLOOP.
    ENDLOOP.

    IF lt_old_fo IS NOT INITIAL.
      LOOP AT lt_old_fo ASSIGNING <fs_old>.
        CALL METHOD lcl_db=>queue
          EXPORTING
            iv_key     = <fs_old>-zuniqkey
            iv_item    = <fs_old>-zuinqkey_item
            iv_status  = 'EDI-R'
            iv_message = 'Pre-TM Optimization FO Type Determined. EDI Invoice Relevant'
            iv_tor_id  = <fs_old>-tor_id
            iv_set_tor = abap_true.
      ENDLOOP.
      CALL METHOD lcl_db=>flush.

      LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
        READ TABLE lt_old_fo TRANSPORTING NO FIELDS
             WITH TABLE KEY zuniqkey = <fs_inv>-zuniqkey zuinqkey_item = <fs_inv>-zuinqkey_item.
        IF sy-subrc = 0.
          DELETE lt_ztm_carr_invoice.
        ENDIF.
      ENDLOOP.
      LOOP AT lt_po_inv ASSIGNING <fs_po_inv>.
        READ TABLE lt_old_fo TRANSPORTING NO FIELDS
             WITH TABLE KEY zuniqkey = <fs_po_inv>-zuniqkey zuinqkey_item = <fs_po_inv>-zuinqkey_item.
        IF sy-subrc = 0.
          DELETE lt_po_inv.
        ENDIF.
      ENDLOOP.
      LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
        READ TABLE lt_old_btd TRANSPORTING NO FIELDS WITH TABLE KEY table_line = <fs_tordrf>-btd_id.
        IF sy-subrc = 0.
          DELETE lt_d_tordrf.
        ENDIF.
      ENDLOOP.
    ENDIF.

    IF lt_ztm_carr_invoice IS INITIAL.
      RETURN.
    ENDIF.

    "--- BOL number (BTD type ZBL) per FO ----------------------------------
    LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
      INSERT <fs_tordrf>-parent_key INTO TABLE lt_fo_parent.
    ENDLOOP.
    IF lt_fo_parent IS NOT INITIAL.
      SELECT parent_key btd_id
        FROM /scmtms/d_tordrf
        INTO TABLE lt_d_tordrf_bol
        FOR ALL ENTRIES IN lt_fo_parent
        WHERE btd_tco    = 'ZBL'
          AND parent_key = lt_fo_parent-table_line.
      SORT lt_d_tordrf_bol BY parent_key.
      LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
        READ TABLE lt_d_tordrf_bol INTO ls_bol
             WITH KEY parent_key = <fs_tordrf>-parent_key BINARY SEARCH.
        IF sy-subrc = 0.
          <fs_tordrf>-bl_number = ls_bol-btd_id.
        ENDIF.
      ENDLOOP.
    ENDIF.
    " (Removed: SELECTs of BTD types 001/58 into LT_D_TORDRF_DTR*; result never used.)
  ENDIF.

*--- Multiple FO for one PO -> FLAG = 'X' (was MODIFY ... WHERE in a loop) --
  LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
    CLEAR: <fs_tordrf>-flag, <fs_tordrf>-flag1.
    READ TABLE lt_btd_cnt ASSIGNING <fs_cnt> WITH TABLE KEY btd_id = <fs_tordrf>-btd_id.
    IF sy-subrc = 0.
      <fs_cnt>-cnt = <fs_cnt>-cnt + 1.
    ELSE.
      ls_btd_cnt-btd_id = <fs_tordrf>-btd_id.
      ls_btd_cnt-cnt    = 1.
      INSERT ls_btd_cnt INTO TABLE lt_btd_cnt.
    ENDIF.
  ENDLOOP.
  LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
    READ TABLE lt_btd_cnt ASSIGNING <fs_cnt> WITH TABLE KEY btd_id = <fs_tordrf>-btd_id.
    IF sy-subrc = 0.
      IF <fs_cnt>-cnt > 1.
        <fs_tordrf>-flag = 'X'.
      ENDIF.
    ENDIF.
  ENDLOOP.

  SORT lt_d_tordrf BY btd_id flag.
  lt_d_tordrf1 = lt_d_tordrf.
  SORT lt_d_tordrf1 BY btd_id bl_number flag.

*--- DEF111: inbound delivery (DTR ZID1) check --------------------------
  IF lt_po_keys IS NOT INITIAL.
    SELECT tordrf~parent_key tordrf~btd_tco tordrf~btd_id
           torrot~db_key torrot~tor_id torrot~tor_type torrot~tor_type AS trq_type
           torrot~tor_cat
      FROM /scmtms/d_tordrf AS tordrf
      INNER JOIN /scmtms/d_torrot AS torrot ON torrot~db_key = tordrf~parent_key
      INTO CORRESPONDING FIELDS OF TABLE lt_dtr_tmp
      FOR ALL ENTRIES IN lt_po_keys
      WHERE tordrf~btd_id = lt_po_keys-table_line.

    IF lt_dtr_tmp IS NOT INITIAL.
      LOOP AT lt_dtr_tmp ASSIGNING <fs_dtr_tmp>.
        INSERT <fs_dtr_tmp>-parent_key INTO TABLE lt_dtr_parent.
      ENDLOOP.

      SELECT tordrf~parent_key tordrf~btd_tco tordrf~btd_id
             torrot~db_key torrot~tor_id torrot~tor_type torrot~tor_id AS trq_id
             torrot~tor_type AS trq_type torrot~tor_cat
        FROM /scmtms/d_tordrf AS tordrf
        INNER JOIN /scmtms/d_torrot AS torrot ON torrot~db_key = tordrf~parent_key
        INTO CORRESPONDING FIELDS OF TABLE lt_dtr
        FOR ALL ENTRIES IN lt_dtr_parent
        WHERE tordrf~parent_key = lt_dtr_parent-table_line
          AND tordrf~btd_tco    = '1123'.

      IF lt_dtr IS NOT INITIAL.
        LOOP AT lt_dtr ASSIGNING <fs_dtr>.
          CLEAR: <fs_dtr>-trq_type, <fs_dtr>-trq_id.
          " Same as the original |{ btd_id ALPHA = IN }| into a TOR_ID-typed field
          PERFORM alpha_in USING <fs_dtr>-btd_id CHANGING lv_btd_alpha.
          <fs_dtr>-trq_id = lv_btd_alpha.
          lv_tor_id_db    = lv_btd_alpha.
          INSERT lv_tor_id_db INTO TABLE lt_trq_ids.
        ENDLOOP.

        IF lt_trq_ids IS NOT INITIAL.
          SELECT trq_id trq_type
            FROM /scmtms/d_trqrot
            INTO TABLE lt_dtr_trq
            FOR ALL ENTRIES IN lt_trq_ids
            WHERE trq_id = lt_trq_ids-table_line.
          " STABLE sort + BINARY SEARCH gives the same first hit as the old linear READ
          SORT lt_dtr_trq STABLE BY trq_id.
          lt_dtr_trq2 = lt_dtr_trq.
          SORT lt_dtr_trq2 BY trq_id trq_type.

          LOOP AT lt_dtr ASSIGNING <fs_dtr>.
            CLEAR <fs_dtr>-trq_type.
            READ TABLE lt_dtr_trq INTO ls_dtr_trq WITH KEY trq_id = <fs_dtr>-trq_id BINARY SEARCH.
            IF sy-subrc = 0.
              <fs_dtr>-trq_type = ls_dtr_trq-trq_type.
            ENDIF.
          ENDLOOP.

          SORT lt_dtr STABLE BY parent_key.
          LOOP AT lt_dtr_tmp ASSIGNING <fs_dtr_tmp>.
            CLEAR <fs_dtr_tmp>-trq_type.
            READ TABLE lt_dtr INTO ls_dtr WITH KEY parent_key = <fs_dtr_tmp>-parent_key BINARY SEARCH.
            IF sy-subrc = 0.
              <fs_dtr_tmp>-trq_type = ls_dtr-trq_type.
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
    PERFORM alpha_in USING <fs_inv>-po CHANGING lv_po_src.
    lv_po = lv_po_src.
    lv_s1 = lcl_log=>strip0( lv_po ).

    " DEF111: DTR inbound must exist
    lv_dtr_ok = abap_false.
    READ TABLE lt_dtr_tmp INTO ls_dtr
         WITH KEY btd_id = lv_po tor_cat = 'FU' trq_type = 'ZID1' BINARY SEARCH.
    IF sy-subrc = 0.
      READ TABLE lt_dtr INTO ls_dtr
           WITH KEY parent_key = ls_dtr-parent_key tor_cat = 'FU' trq_type = 'ZID1' BINARY SEARCH.
      IF sy-subrc = 0.
        PERFORM alpha_in USING ls_dtr-btd_id CHANGING lv_btd_alpha.
        lv_tor = lv_btd_alpha.
        READ TABLE lt_dtr_trq2 TRANSPORTING NO FIELDS
             WITH KEY trq_id = lv_tor trq_type = 'ZID1' BINARY SEARCH.
        IF sy-subrc = 0.
          lv_dtr_ok = abap_true.
        ENDIF.
      ENDIF.
    ENDIF.
    IF lv_dtr_ok = abap_false.
      <fs_inv>-status = 'PARKED'.
      CONCATENATE 'No Inbound Delivery found for PO' lv_s1 INTO <fs_inv>-message SEPARATED BY space.
      APPEND <fs_inv> TO lt_ztm_carr_invoice_eml.
      CONTINUE.
    ENDIF.

    READ TABLE lt_d_tordrf INTO ls_d_tordrf WITH KEY btd_id = lv_po BINARY SEARCH.
    IF sy-subrc <> 0.
      CONCATENATE 'No Freight Order found for PO' lv_s1 INTO <fs_inv>-message SEPARATED BY space.
      <fs_inv>-status = 'ERROR'.
      APPEND <fs_inv> TO lt_ztm_carr_invoice_eml.
      CONTINUE.
    ENDIF.

    IF ls_d_tordrf-flag = 'X'.                       " multiple FO for one PO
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
        lv_tabix = sy-tabix.
        LOOP AT lt_d_tordrf1 ASSIGNING <fs_d1> FROM lv_tabix.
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
    LOOP AT lt_ztm_carr_invoice_eml ASSIGNING <fs_eml>.
      CALL METHOD lcl_db=>queue
        EXPORTING
          iv_key     = <fs_eml>-zuniqkey
          iv_item    = <fs_eml>-zuinqkey_item
          iv_status  = <fs_eml>-status
          iv_message = <fs_eml>-message.
      lv_processed_rec_cnt = lv_processed_rec_cnt + 2.
      CALL METHOD lcl_log=>add EXPORTING iv_type = 'E' iv_v1 = <fs_eml>-message.
      IF <fs_eml>-status = 'PARKED'.
        lv_parked_rec_cnt = lv_parked_rec_cnt + 1.
      ELSE.
        lv_error_rec_cnt = lv_error_rec_cnt + 1.
      ENDIF.
      CONCATENATE 'Setting Status to "' <fs_eml>-status '"' INTO lv_msg.
      CALL METHOD lcl_log=>add EXPORTING iv_type = 'E' iv_v1 = lv_msg.
    ENDLOOP.
    CALL METHOD lcl_db=>flush.
    CALL METHOD lcl_log=>flush.
  ENDIF.

  IF lt_ztm_carr_invoice_inv IS INITIAL.
*======================================================================*
* Nothing to create: spool + save log
*======================================================================*
    IF lv_error_rec_cnt > 0 AND lt_ztm_carr_invoice IS INITIAL.
      PERFORM write_count USING 'Total Number of Invoices processed with Status Error =' lv_error_rec_cnt.
    ELSEIF lv_parked_rec_cnt > 0 AND lt_ztm_carr_invoice IS INITIAL.
      PERFORM write_count USING 'Total Number of Invoices processed with Status Parked =' lv_parked_rec_cnt.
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
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv> WHERE type = 'X'.
    CLEAR <fs_iv>-filename.
    PERFORM alpha_in USING <fs_iv>-po CHANGING lv_po_src.
    lv_po = lv_po_src.
    READ TABLE lt_d_tordrf1 ASSIGNING <fs_d1>
         WITH KEY btd_id = lv_po bl_number = <fs_iv>-bol flag = 'X' flag1 = 'X' BINARY SEARCH.
    IF sy-subrc <> 0.
      READ TABLE lt_d_tordrf2 ASSIGNING <fs_d1> WITH KEY btd_id = lv_po BINARY SEARCH.
    ENDIF.
    IF sy-subrc = 0.
      <fs_iv>-filename = <fs_d1>-db_key.              " FO GUID
      <fs_iv>-tor_id   = <fs_d1>-tor_id.              " FO number
    ENDIF.
  ENDLOOP.

  " Copy FO onto the main table (hashed lookup instead of linear READ)
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    INSERT <fs_iv> INTO TABLE lt_inv_h.
  ENDLOOP.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    READ TABLE lt_inv_h ASSIGNING <fs_ih>
         WITH TABLE KEY zuniqkey = <fs_inv>-zuniqkey zuinqkey_item = <fs_inv>-zuinqkey_item.
    IF sy-subrc = 0.
      <fs_inv>-tor_id   = <fs_ih>-tor_id.
      <fs_inv>-filename = <fs_ih>-filename.
    ENDIF.
  ENDLOOP.
  FREE lt_inv_h.

*--- 189448 Scenario 1: several invoices for one Carrier/FO --------------
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    ls_car_tor-carrier = <fs_iv>-carrier.
    ls_car_tor-tor_id  = <fs_iv>-tor_id.
    INSERT ls_car_tor INTO TABLE lt_car_tor.
  ENDLOOP.
  IF lt_car_tor IS NOT INITIAL.
    SELECT carrier tor_id carr_invoice type
      FROM ztm_carr_invoice
      INTO TABLE lt_carr_invoice_tm
      FOR ALL ENTRIES IN lt_car_tor
      WHERE carrier = lt_car_tor-carrier
        AND tor_id  = lt_car_tor-tor_id
        AND carr_invoice IS NOT NULL.
  ENDIF.

  SORT lt_ztm_carr_invoice BY carrier tor_id zuniqkey zuinqkey_item.
  CLEAR: lv_grp_carrier, lv_grp_tor, lv_grp_started.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <fs_inv>.
    READ TABLE lt_car_tor TRANSPORTING NO FIELDS
         WITH TABLE KEY carrier = <fs_inv>-carrier tor_id = <fs_inv>-tor_id.
    IF sy-subrc <> 0.
      CONTINUE.
    ENDIF.
    IF lv_grp_started = abap_true
       AND <fs_inv>-carrier = lv_grp_carrier
       AND <fs_inv>-tor_id  = lv_grp_tor.
      lv_error_rec_cnt = lv_error_rec_cnt + 1.
      PERFORM key_message USING <fs_inv> ':Multiple Carrier Invoices for FO/SCAC Combination.'
                          CHANGING lv_msg.
      PERFORM set_error USING 'ERROR' lv_msg CHANGING <fs_inv>.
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
    LOOP AT lt_carr_invoice_tm ASSIGNING <fs_tm>.
      INSERT <fs_tm>-carr_invoice INTO TABLE lt_sfir_ids.
    ENDLOOP.
    SELECT sfir_id
      FROM /scmtms/d_sf_rot
      INTO TABLE lt_sf_det
      FOR ALL ENTRIES IN lt_sfir_ids
      WHERE sfir_id = lt_sfir_ids-table_line
        AND lifecycle NOT IN lt_const_lifecycle.    " not cancelled / not posted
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
          PERFORM key_message USING <fs_inv> ':Open Carrier Invoice exists for FO/SCAC Combination.'
                              CHANGING lv_msg.
          PERFORM set_error USING 'ERROR' lv_msg CHANGING <fs_inv>.
        ELSE.
          <fs_inv>-type = 'Y'.
        ENDIF.
      ENDLOOP.
    ENDIF.
  ENDIF.
  PERFORM remove_errors.
  CALL METHOD lcl_db=>flush.             " before ZTM_FO_STATUS_CHANGE (may COMMIT)

*--- FO keys still to process -------------------------------------------
  CLEAR lt_tor_key.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    ls_tor_key-key = <fs_iv>-filename.
    APPEND ls_tor_key TO lt_tor_key.
  ENDLOOP.
  SORT lt_tor_key BY key.
  DELETE ADJACENT DUPLICATES FROM lt_tor_key COMPARING key.

*--- FO execution status: read only FOs already 'In Execution' (03) -------
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    lv_tor_id_db = <fs_iv>-tor_id.
    INSERT lv_tor_id_db INTO TABLE lt_tor_ids.
  ENDLOOP.
  IF lt_tor_ids IS NOT INITIAL.
    SELECT tor_id
      FROM /scmtms/d_torrot
      INTO TABLE lt_torrot_exec
      FOR ALL ENTRIES IN lt_tor_ids
      WHERE tor_id    = lt_tor_ids-table_line
        AND execution = '03'.
    SORT lt_torrot_exec BY tor_id.
  ENDIF.

  SORT lt_ztm_carr_invoice_inv BY zuniqkey zuinqkey_item.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    lv_s1 = lcl_log=>strip0( <fs_iv>-zuniqkey ).
    lv_s2 = lcl_log=>strip0( <fs_iv>-zuinqkey_item ).
    CONCATENATE 'Processing of Invoice File Key' lv_s1 INTO lv_msg SEPARATED BY space.
    CONCATENATE lv_msg '/' lv_s2 INTO lv_msg.
    CALL METHOD lcl_log=>add EXPORTING iv_type = 'S' iv_v1 = lv_msg.
    gv_srno = gv_srno + 1.

    lv_fo = lcl_log=>strip0( <fs_iv>-tor_id ).
    CONCATENATE 'Freight Order#' lv_fo 'found' INTO lv_msg SEPARATED BY space.
    CALL METHOD lcl_log=>add EXPORTING iv_type = 'S' iv_v1 = lv_msg.

    READ TABLE lt_torrot_exec TRANSPORTING NO FIELDS WITH KEY tor_id = <fs_iv>-tor_id BINARY SEARCH.
    IF sy-subrc = 0.
      CONCATENATE 'FO#' lv_fo `already in 'In Execution' Status` INTO lv_msg SEPARATED BY space.
      CALL METHOD lcl_log=>add EXPORTING iv_type = 'S' iv_v1 = lv_msg.
    ELSE.
      ls_tor_root_d-key    = <fs_iv>-filename.
      ls_tor_root_d-tor_id = <fs_iv>-tor_id.
      APPEND ls_tor_root_d TO lt_tor_root_d.
      CONCATENATE 'Updating FO#' lv_fo 'Execution Status to' INTO lv_msg SEPARATED BY space.
      CALL METHOD lcl_log=>add EXPORTING iv_type = 'S' iv_v1 = lv_msg iv_v2 = `'In Execution'.`.
    ENDIF.
  ENDLOOP.
  CALL METHOD lcl_log=>flush.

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
    " Generic reference + dynamic call: the returning type need not be known
    CALL METHOD /scmtms/cl_doc_flow_factory=>get_instance
      EXPORTING
        iv_bo_key   = /scmtms/if_tor_c=>sc_bo_key
      RECEIVING
        ro_doc_flow = lo_doc_flow.
    CALL METHOD lo_doc_flow->('GET_DOC_FLOW')
      EXPORTING
        iv_direction         = 'A'
        iv_node_key          = /scmtms/if_tor_c=>sc_node-root
        it_key               = lt_tor_key
      CHANGING
        ct_doc_flow          = lt_doc_flow
        ct_doc_flow_relation = lt_doc_flow_relation.

    CALL METHOD /scmtms/cl_tor_helper_common=>get_parties
      EXPORTING
        it_tor_key   = lt_tor_key
      IMPORTING
        et_tor_party = lt_tor_party.
  ENDIF.

  LOOP AT lt_tor_party ASSIGNING <fs_party>.
    ls_party_key-parent_key = <fs_party>-parent_key.
    ls_party_key-party_uuid = <fs_party>-party_uuid.
    INSERT ls_party_key INTO TABLE lt_party_idx.
  ENDLOOP.

*--- Posted carrier invoices (ZCIV / 12) of the FOs -------------------------
  LOOP AT lt_doc_flow_relation ASSIGNING <fs_rel>.
    INSERT <fs_rel>-source_key INTO TABLE lt_src_keys.
  ENDLOOP.
  IF lt_src_keys IS NOT INITIAL.
    SELECT bu~title_let
           sfi~parent_key sfi~tor_root_key sfi~consignee_key
           sfr~db_key sfr~sfir_id sfr~sfir_type sfr~sfir_category sfr~creation_type sfr~lifecycle
           sfr~logsys sfr~bill_from_party sfr~tsp_uuid
           torr~tor_id torr~db_key torr~tor_cat torr~tor_type
           bu~partner
           torr~dgo_indicator
      FROM /scmtms/d_sf_itm AS sfi
      INNER JOIN /scmtms/d_sf_rot AS sfr  ON sfr~db_key = sfi~parent_key
      INNER JOIN /scmtms/d_torrot AS torr ON torr~db_key = sfi~tor_root_key
      INNER JOIN but000 AS bu             ON bu~partner_guid = sfr~tsp_uuid
      INTO TABLE lt_data
      FOR ALL ENTRIES IN lt_src_keys
      WHERE torr~db_key   = lt_src_keys-table_line
        AND sfr~sfir_type = 'ZCIV'
        AND sfr~lifecycle = '12'.
  ENDIF.

  LOOP AT lt_data ASSIGNING <fs_data>.
    CLEAR: <fs_data>-missing_carrier_flg, <fs_data>-comb_key.
    CONCATENATE <fs_data>-tor_id <fs_data>-partner INTO <fs_data>-comb_key.
    READ TABLE lt_party_idx TRANSPORTING NO FIELDS
         WITH TABLE KEY parent_key = <fs_data>-tor_key party_uuid = <fs_data>-bill_from_party.
    IF sy-subrc = 0.
      <fs_data>-missing_carrier_flg = '0'.
    ELSE.
      <fs_data>-missing_carrier_flg = 'X'.
      APPEND <fs_data> TO lt_data_fo_miss_carr.
    ENDIF.
    INSERT <fs_data> INTO TABLE lt_data_by_tor.
  ENDLOOP.

*--- Carrier of the Z table missing on the FO --------------------------------
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv>.
    lv_tor_key = <fs_iv>-filename.
    READ TABLE lt_partner INTO ls_partner WITH TABLE KEY partner = <fs_iv>-carrier.
    IF sy-subrc <> 0.
      CONTINUE.
    ENDIF.
    READ TABLE lt_party_idx TRANSPORTING NO FIELDS
         WITH TABLE KEY parent_key = lv_tor_key party_uuid = ls_partner-partner_guid.
    IF sy-subrc = 0.
      CONTINUE.
    ENDIF.
    CLEAR ls_data_miss.
    ls_data_miss-tor_key  = lv_tor_key.
    ls_data_miss-partner  = ls_partner-partner.
    ls_data_miss-tsp_uuid = ls_partner-partner_guid.
    APPEND ls_data_miss TO lt_data_fo_miss_carr.
    " 214643 One invoice BP is added but not reflecting in Charges
    CLEAR ls_ztm_but000.
    ls_ztm_but000-partner      = ls_partner-partner.
    ls_ztm_but000-partner_guid = ls_partner-partner_guid.
    APPEND ls_ztm_but000 TO lt_ztm_but000.

    lv_fo = lcl_log=>strip0( <fs_iv>-tor_id ).
    CONCATENATE 'Adding Business Partner' ls_partner-partner 'for FO#' INTO lv_msg SEPARATED BY space.
    CALL METHOD lcl_log=>add EXPORTING iv_type = 'S' iv_v1 = lv_msg iv_v2 = lv_fo.
  ENDLOOP.
  CALL METHOD lcl_log=>flush.

*--- Add missing carriers to the FOs: one MODIFY + SAVE ----------------------
  SORT lt_data_fo_miss_carr BY tor_key partner tsp_uuid.
  DELETE ADJACENT DUPLICATES FROM lt_data_fo_miss_carr COMPARING tor_key partner tsp_uuid.
  LOOP AT lt_data_fo_miss_carr ASSIGNING <fs_miss>.
    CLEAR: ls_tor_party_d, ct_mod.
    ls_tor_party_d-party_rco      = /scmtms/if_common_c=>c_party_rco-additional_agreement_party.
    ls_tor_party_d-party_id       = <fs_miss>-partner.
    ls_tor_party_d-party_uuid     = <fs_miss>-tsp_uuid.
    ls_tor_party_d-set_by_service = /scmtms/if_common_c=>c_set_by_service-b2b_inbd_comm.
    CALL METHOD /scmtms/cl_mod_helper=>mod_create_single
      EXPORTING
        is_data        = ls_tor_party_d
        iv_parent_key  = <fs_miss>-tor_key
        iv_root_key    = <fs_miss>-tor_key
        iv_node        = /scmtms/if_tor_c=>sc_node-party
        iv_source_node = /scmtms/if_tor_c=>sc_node-root
        iv_association = /scmtms/if_tor_c=>sc_association-root-party
      CHANGING
        ct_mod         = ct_mod.
    APPEND LINES OF ct_mod TO it_mod.
  ENDLOOP.
  IF it_mod IS NOT INITIAL AND p_commit = 'X'.
    lo_tmgr       = /bobf/cl_tra_trans_mgr_factory=>get_transaction_manager( ).
    lo_srvmgr_tor = /bobf/cl_tra_serv_mgr_factory=>get_service_manager( /scmtms/if_tor_c=>sc_bo_key ).
    CALL METHOD lo_srvmgr_tor->modify
      EXPORTING
        it_modification = it_mod
      IMPORTING
        eo_message      = lo_message.
    CALL METHOD lo_tmgr->save
      IMPORTING
        eo_message = lo_message.
  ENDIF.

*--- Per invoice: add charges (qRFC) and create carrier invoice ---------------
  CREATE OBJECT lo_abap1_n.

  " FO references grouped by TOR_ID once (was LOOP WHERE per invoice)
  LOOP AT lt_d_tordrf ASSIGNING <fs_tordrf>.
    INSERT <fs_tordrf> INTO TABLE lt_tordrf_by_tor.
  ENDLOOP.

  lv_st_dt   = sy-datum.
  lv_st_time = sy-uzeit.

  SORT lt_ztm_carr_invoice_inv BY zuniqkey zuinqkey_item.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <fs_iv> WHERE type = 'X'.
    CLEAR: lt_ztm_carr_invoice2, lt_t_tordrf, lt_ztm_t_data, lt_inv_alv.
    lv_tor_key_s-key = <fs_iv>-filename.

    lv_fo = lcl_log=>strip0( <fs_iv>-tor_id ).
    CLEAR ls_trfcqin.
    CONCATENATE 'ZFO_' lv_fo INTO ls_trfcqin-qname.
    APPEND ls_trfcqin TO lt_trfcqin.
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

    " Only the ALV result is used; the other exporting parameters are not received.
    CALL METHOD lo_abap1_n->create_carrier_invoice_new3
      EXPORTING
        iv_commit                  = p_commit
        lt_ztm_carr_invoice        = lt_ztm_carr_invoice2
        lt_ztm_but000              = lt_ztm_but000
      IMPORTING
        et_ztm_carrier_invoice_alv = lt_inv_alv.

    LOOP AT lt_inv_alv ASSIGNING <fs_alv> WHERE status = 'CARRIER'.
      CALL METHOD lcl_log=>add EXPORTING iv_type = 'S' iv_v1 = <fs_alv>-message.
    ENDLOOP.
  ENDLOOP.
  CALL METHOD lcl_log=>flush.

  IF p_commit IS NOT INITIAL.
    PERFORM app_log_save.
    CALL FUNCTION 'BAPI_TRANSACTION_COMMIT'.
    IF lv_error_rec_cnt > 0.
      PERFORM write_count USING 'Total Number of document Errored =' lv_error_rec_cnt.
    ENDIF.
  ENDIF.

*--- Wait for the qRFC queues, then mail the ones still stuck -----------------
  lv_en_dt   = sy-datum.
  lv_en_time = sy-uzeit.
  IF lt_trfcqin IS NOT INITIAL.
    SORT lt_trfcqin BY qname.
    DELETE ADJACENT DUPLICATES FROM lt_trfcqin COMPARING qname.   " one queue per FO
    DO v_qrf_do TIMES.
      v_cnt_n = v_cnt_n + 1.
      CLEAR lt_trfcqin_1.
      SELECT * FROM trfcqin
        INTO TABLE lt_trfcqin_1
        FOR ALL ENTRIES IN lt_trfcqin
        WHERE qname = lt_trfcqin-qname
          AND ( qrfcdatum BETWEEN lv_st_dt   AND lv_en_dt )
          AND ( qrfcuzeit BETWEEN lv_st_time AND lv_en_time ).
      IF sy-subrc = 0.
        WAIT UP TO v_qrf_delay_time SECONDS.
      ELSE.
        EXIT.
      ENDIF.
    ENDDO.
    IF v_cnt_n <= v_qrf_do AND lt_trfcqin_1 IS NOT INITIAL.
      CREATE OBJECT lo_mail.
      CALL METHOD lo_mail->send_email_qrfc_name
        EXPORTING
          iv_commit  = p_commit
          it_trfcqin = lt_trfcqin_1.
    ENDIF.
  ENDIF.
  " (Removed: everything after the former 'CHECK 1 = 2.' was unreachable.)

*----------------------------------------------------------------------*
* Mark a row as error, log it and queue the DB update
*----------------------------------------------------------------------*
FORM set_error USING    iv_status  TYPE csequence
                        iv_message TYPE string
               CHANGING cs_row     TYPE ztm_carr_invoice.
  cs_row-type        = 'X'.
  cs_row-status      = iv_status.
  cs_row-message     = iv_message.
  cs_row-changedby   = sy-uname.
  cs_row-changedon   = sy-datum.
  cs_row-changedtime = sy-uzeit.
  CALL METHOD lcl_log=>add EXPORTING iv_type = 'E' iv_v1 = cs_row-message.
  CALL METHOD lcl_db=>queue
    EXPORTING
      iv_key     = cs_row-zuniqkey
      iv_item    = cs_row-zuinqkey_item
      iv_status  = cs_row-status
      iv_message = cs_row-message.
ENDFORM.                    "set_error

*----------------------------------------------------------------------*
* "<key>-<item><text>" with leading zeros removed
*----------------------------------------------------------------------*
FORM key_message USING    is_row  TYPE ztm_carr_invoice
                          iv_text TYPE csequence
                 CHANGING cv_msg  TYPE string.
  DATA: lv_k TYPE string,
        lv_i TYPE string.
  lv_k = lcl_log=>strip0( is_row-zuniqkey ).
  lv_i = lcl_log=>strip0( is_row-zuinqkey_item ).
  CONCATENATE lv_k '-' lv_i iv_text INTO cv_msg.
ENDFORM.                    "key_message

*----------------------------------------------------------------------*
* Remove rows set to TYPE = 'X' / STATUS = 'ERROR' from both tables
*----------------------------------------------------------------------*
FORM remove_errors.
  FIELD-SYMBOLS <ls_row> TYPE ztm_carr_invoice.
  DATA ls_key TYPE ty_inv_key.
  CLEAR lt_err_keys.
  LOOP AT lt_ztm_carr_invoice ASSIGNING <ls_row> WHERE type = 'X' AND status = 'ERROR'.
    ls_key-zuniqkey      = <ls_row>-zuniqkey.
    ls_key-zuinqkey_item = <ls_row>-zuinqkey_item.
    INSERT ls_key INTO TABLE lt_err_keys.
  ENDLOOP.
  CHECK lt_err_keys IS NOT INITIAL.
  DELETE lt_ztm_carr_invoice WHERE type = 'X' AND status = 'ERROR'.
  LOOP AT lt_ztm_carr_invoice_inv ASSIGNING <ls_row>.
    READ TABLE lt_err_keys TRANSPORTING NO FIELDS
         WITH TABLE KEY zuniqkey = <ls_row>-zuniqkey zuinqkey_item = <ls_row>-zuinqkey_item.
    IF sy-subrc = 0.
      DELETE lt_ztm_carr_invoice_inv.
    ENDIF.
  ENDLOOP.
ENDFORM.                    "remove_errors

*----------------------------------------------------------------------*
* ALPHA input conversion. The result keeps the length of CV_OUT, so pass
* a field of the same type as the source (same as |{ x ALPHA = IN }|).
*----------------------------------------------------------------------*
FORM alpha_in USING iv_in TYPE any CHANGING cv_out TYPE any.
  CALL FUNCTION 'CONVERSION_EXIT_ALPHA_INPUT'
    EXPORTING
      input  = iv_in
    IMPORTING
      output = cv_out.
ENDFORM.                    "alpha_in

*----------------------------------------------------------------------*
* Spool line "<text> <number>"
*----------------------------------------------------------------------*
FORM write_count USING iv_text TYPE csequence iv_count TYPE i.
  DATA lv_num(12) TYPE c.
  WRITE iv_count TO lv_num LEFT-JUSTIFIED NO-GROUPING.
  WRITE: / iv_text, lv_num.
ENDFORM.                    "write_count

*----------------------------------------------------------------------*
* Local class implementations
*----------------------------------------------------------------------*
CLASS lcl_db IMPLEMENTATION.
  METHOD queue.
    " Build the update row from the full DB image, so UPDATE ... FROM TABLE
    " changes only STATUS / MESSAGE / CHANGED* (/ TOR_ID) and keeps all
    " other columns.
    FIELD-SYMBOLS <ls_orig> TYPE ztm_carr_invoice.
    READ TABLE mt_orig ASSIGNING <ls_orig>
         WITH TABLE KEY zuniqkey = iv_key zuinqkey_item = iv_item.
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
  ENDMETHOD.                    "queue

  METHOD flush.
    IF mt_upd IS INITIAL.
      RETURN.
    ENDIF.
    UPDATE ztm_carr_invoice FROM TABLE mt_upd.
    CLEAR mt_upd.
  ENDMETHOD.                    "flush
ENDCLASS.                    "lcl_db IMPLEMENTATION

CLASS lcl_log IMPLEMENTATION.
  METHOD add.
    DATA ls_msg TYPE bal_s_msg.
    ls_msg-msgty = iv_type.
    ls_msg-msgid = 'DUMMY'.
    ls_msg-msgno = '000'.
    ls_msg-msgv1 = iv_v1.
    ls_msg-msgv2 = iv_v2.
    APPEND ls_msg TO lt_msg_l.
  ENDMETHOD.                    "add

  METHOD flush.
    LOOP AT lt_msg_l INTO wa_msg_ls.
      PERFORM app_log_add_msg USING c_probclass_very_high.
    ENDLOOP.
    CLEAR: lt_msg_l, wa_msg_ls.
  ENDMETHOD.                    "flush

  METHOD strip0.
    rv_val = iv_val.
    SHIFT rv_val LEFT DELETING LEADING '0'.
  ENDMETHOD.                    "strip0
ENDCLASS.                    "lcl_log IMPLEMENTATION

INCLUDE ztm_fo_create_carr_invoice_f01.
