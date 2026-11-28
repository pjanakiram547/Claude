"! <p class="shorttext synchronized">RA-094 Data retrieval for export label printing</p>
"! Implements FS RA-094 section 12.4 "Processing Logic / Output":
"! selection (TU / delivery / GI date / ship-to), delivery data via
"! /SCWM/CL_DLV_MANAGEMENT_PRD, item hierarchy (/SCDL/DB_GROUP), batch
"! production / expiration dates (MCH1), label quantity (nested HUs),
"! Z006 certificate text, ship-to and ship-from addresses and the
"! minus-one-working-day calculation.
"!
"! All reads are done in bulk per document key list (FS 12.8: no per-row
"! database or text API calls during search).
"!
"! Lines marked "VERIFY" use release-specific EWM signatures that must be
"! confirmed in SE24/SE37 on the target S/4HANA release during build.
CLASS zcl_explbl_data DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    TYPES tt_item TYPE STANDARD TABLE OF zc_explbl_item WITH EMPTY KEY.

    TYPES tt_r_tu      TYPE RANGE OF /scwm/tu_dlv-tu_num.
    TYPES tt_r_docno   TYPE RANGE OF /scdl/db_proch_o-docno.
    TYPES tt_r_date    TYPE RANGE OF d.
    TYPES tt_r_country TYPE RANGE OF adrc-country.
    TYPES tt_r_partner TYPE RANGE OF /scdl/db_bploc-partyno.
    TYPES tt_r_name    TYPE RANGE OF adrc-mc_name1.

    TYPES:
      BEGIN OF ty_selection,
        lgnum   TYPE /scwm/lgnum,
        tu      TYPE tt_r_tu,
        docno   TYPE tt_r_docno,
        gi_date TYPE tt_r_date,
        country TYPE tt_r_country,
        ship_to TYPE tt_r_partner,
        name    TYPE tt_r_name,
      END OF ty_selection.

    TYPES:
      BEGIN OF ty_address,
        name1       TYPE string,
        name2       TYPE string,
        house_no    TYPE string,
        street      TYPE string,
        street2     TYPE string,
        city        TYPE string,
        region      TYPE string,
        postal_code TYPE string,
        country     TYPE string,
        building    TYPE string,
      END OF ty_address.

    "! Returns the product rows (hierarchy level 0 items) for the selection.
    METHODS get_items
      IMPORTING is_sel          TYPE ty_selection
      RETURNING VALUE(rt_items) TYPE tt_item
      RAISING   zcx_explbl.

    "! Distinct batch numbers of a delivery item incl. batch-split children (sorted).
    METHODS get_batches
      IMPORTING iv_docno          TYPE /scdl/db_proch_o-docno
                iv_itemno         TYPE zc_explbl_item-deliveryitem
      RETURNING VALUE(rt_batches) TYPE string_table.

    "! Ship-to name and address (BAPI_BUPA_ADDRESS_GETDETAIL / _CENTRAL_GETDETAIL).
    METHODS get_ship_to_address
      IMPORTING iv_partner        TYPE bu_partner
      RETURNING VALUE(rs_address) TYPE ty_address.

    "! Ship-from (plant) name and address from the warehouse supply-chain unit.
    "! BUILDING carries the USDA establishment number.
    METHODS get_ship_from_address
      IMPORTING iv_lgnum          TYPE /scwm/lgnum
      RETURNING VALUE(rs_address) TYPE ty_address
      RAISING   zcx_explbl.

    "! Date minus one working day according to the plant factory calendar.
    METHODS minus_one_working_day
      IMPORTING iv_date        TYPE d
                iv_lgnum       TYPE /scwm/lgnum
      RETURNING VALUE(rv_date) TYPE d
      RAISING   zcx_explbl.

  PRIVATE SECTION.
    CONSTANTS:
      c_doccat_pdo   TYPE /scdl/dl_doccat VALUE 'PDO',
      c_text_cert    TYPE c LENGTH 4 VALUE 'Z006',
      c_party_shipto TYPE /scdl/db_bploc-party_role VALUE 'STPRT',
      c_tst_gi       TYPE /scdl/db_date-tsttype VALUE 'EGOODSISSUE',
      c_tst_plan     TYPE /scdl/db_date-tst_category VALUE 'PLAN'.

    TYPES:
      BEGIN OF ty_doc,
        docid  TYPE /scdl/db_proch_o-docid,
        docno  TYPE /scdl/db_proch_o-docno,
        tu_num TYPE /scwm/tu_dlv-tu_num,
      END OF ty_doc,
      tt_doc TYPE SORTED TABLE OF ty_doc WITH UNIQUE KEY docid.
    TYPES tt_r_docid TYPE RANGE OF /scdl/db_proch_o-docid.

    TYPES:
      BEGIN OF ty_batch_date,
        matnr TYPE mch1-matnr,
        charg TYPE mch1-charg,
        hsdat TYPE mch1-hsdat,
        vfdat TYPE mch1-vfdat,
      END OF ty_batch_date,
      tt_batch_date TYPE HASHED TABLE OF ty_batch_date WITH UNIQUE KEY matnr charg.

    "! Cache of the last read, so print-time payload building can reuse it.
    DATA mt_items_cache TYPE /scwm/dlv_item_out_prd_tab.
    DATA mt_group_cache TYPE STANDARD TABLE OF /scdl/db_group WITH EMPTY KEY.

    METHODS select_documents
      IMPORTING is_sel         TYPE ty_selection
      RETURNING VALUE(rt_docs) TYPE tt_doc.

    METHODS read_batch_dates
      IMPORTING it_items       TYPE /scwm/dlv_item_out_prd_tab
      RETURNING VALUE(rt_date) TYPE tt_batch_date.

    METHODS get_plant
      IMPORTING iv_lgnum        TYPE /scwm/lgnum
      RETURNING VALUE(rv_werks) TYPE werks_d.

    METHODS to_timestamp
      IMPORTING iv_date      TYPE d
                iv_time      TYPE t
      RETURNING VALUE(rv_ts) TYPE timestamp.
ENDCLASS.


CLASS zcl_explbl_data IMPLEMENTATION.

  METHOD get_items.
    DATA lt_docid   TYPE /scwm/dlv_docid_item_tab.
    DATA lt_headers TYPE /scwm/dlv_header_out_prd_tab.
    DATA lt_items   TYPE /scwm/dlv_item_out_prd_tab.
    DATA lt_huhdr   TYPE /scwm/tt_huhdr_int.
    DATA lt_huitm   TYPE /scwm/tt_huitm_int.

    DATA(lt_docs) = select_documents( is_sel ).
    IF lt_docs IS INITIAL.
      RETURN.
    ENDIF.
    lt_docid = VALUE #( FOR d IN lt_docs ( docid = d-docid doccat = c_doccat_pdo ) ).

    " ---- 1. Delivery / item / HU data (FS 12.4 "Data Retrieval", step 1a)
    DATA(lo_dlv) = /scwm/cl_dlv_management_prd=>get_instance( ).
    TRY.
        " VERIFY: include-data / read-option flags and HU export parameters
        " (FS names et_hu_headers, et_hu_items, et_hu_prd, et_hu_top).
        lo_dlv->query(
          EXPORTING
            iv_doccat       = c_doccat_pdo
            it_docid        = lt_docid
            is_read_options = VALUE #( data_retrival_only = abap_true mix_in_object_instances = abap_true )
            is_include_data = VALUE #( head_partyloc = abap_true head_textline = abap_true
                                       item_refdoc   = abap_true item_hu       = abap_true )
          IMPORTING
            et_headers      = lt_headers
            et_items        = lt_items
            et_hu_headers   = lt_huhdr
            et_hu_items     = lt_huitm ).
      CATCH /scdl/cx_delivery INTO DATA(lx_dlv).
        RAISE EXCEPTION NEW zcx_explbl( textid = zcx_explbl=>delivery_read previous = lx_dlv ).
    ENDTRY.
    mt_items_cache = lt_items.

    " ---- 2. Item hierarchy: only level-0 items are displayed; batch-split
    "         children (PARENT_OBJECT = parent ITEMID) are merged into the parent.
    SELECT docid, itemid, hierarchy_level, parent_object
      FROM /scdl/db_group
      FOR ALL ENTRIES IN @lt_docs
      WHERE docid = @lt_docs-docid
      INTO CORRESPONDING FIELDS OF TABLE @mt_group_cache.

    " ---- 3. Ship-to party / country / name (one join, no per-row BAPI)
    SELECT b~docid, b~partyno, a~country, a~name1, a~name2
      FROM /scdl/db_bploc AS b
      LEFT OUTER JOIN but020 AS bp ON bp~partner = b~partyno
      LEFT OUTER JOIN adrc   AS a  ON a~addrnumber = bp~addrnumber
      FOR ALL ENTRIES IN @lt_docs
      WHERE b~docid      = @lt_docs-docid
        AND b~party_role = @c_party_shipto
      INTO TABLE @DATA(lt_shipto).
    SORT lt_shipto BY docid.

    " ---- 4. Planned goods issue date
    SELECT docid, tstfr
      FROM /scdl/db_date
      FOR ALL ENTRIES IN @lt_docs
      WHERE docid        = @lt_docs-docid
        AND tsttype      = @c_tst_gi
        AND tst_category = @c_tst_plan
      INTO TABLE @DATA(lt_gi).
    SORT lt_gi BY docid.

    " ---- 5. Batch production / expiration dates (MCH1), one bulk read
    DATA(lt_dates) = read_batch_dates( lt_items ).

    " ---- Build one row per delivery / level-0 item
    LOOP AT lt_headers INTO DATA(ls_head).
      DATA(ls_doc) = VALUE #( lt_docs[ docid = ls_head-docid ] OPTIONAL ).

      " Z006 certificate number (delivery-header long text). VERIFY text component.
      DATA(lv_cert) = VALUE string( ).
      LOOP AT ls_head-text INTO DATA(ls_text) WHERE text_type = c_text_cert.
        LOOP AT ls_text-text_lines INTO DATA(ls_line).
          lv_cert = lv_cert && ls_line-tdline.
        ENDLOOP.
      ENDLOOP.

      DATA(ls_ship) = VALUE #( lt_shipto[ docid = ls_head-docid ] OPTIONAL ).
      DATA(ls_gi)   = VALUE #( lt_gi[ docid = ls_head-docid ] OPTIONAL ).
      DATA lv_gi_date TYPE d.
      DATA lv_gi_time TYPE t.
      CLEAR lv_gi_date.
      IF ls_gi-tstfr IS NOT INITIAL.
        CONVERT TIME STAMP ls_gi-tstfr TIME ZONE 'UTC' INTO DATE lv_gi_date TIME lv_gi_time.
      ENDIF.

      LOOP AT mt_group_cache INTO DATA(ls_parent)
           WHERE docid = ls_head-docid AND hierarchy_level = 0.
        DATA(ls_item) = VALUE #( lt_items[ docid = ls_head-docid itemid = ls_parent-itemid ] OPTIONAL ).
        IF ls_item IS INITIAL.
          CONTINUE.
        ENDIF.

        " Parent + batch-split children (child PARENT_OBJECT = parent ITEMID)
        DATA lt_family TYPE /scwm/dlv_item_out_prd_tab.
        CLEAR lt_family.
        LOOP AT lt_items INTO DATA(ls_candidate) WHERE docid = ls_head-docid.
          IF ls_candidate-itemid = ls_parent-itemid
             OR line_exists( mt_group_cache[ docid         = ls_head-docid
                                             itemid        = ls_candidate-itemid
                                             parent_object = ls_parent-itemid ] ).
            APPEND ls_candidate TO lt_family.
          ENDIF.
        ENDLOOP.

        DATA lv_min_hsdat TYPE d.
        DATA lv_max_hsdat TYPE d.
        DATA lv_min_vfdat TYPE d.
        DATA lv_max_vfdat TYPE d.
        CLEAR: lv_min_hsdat, lv_max_hsdat, lv_min_vfdat, lv_max_vfdat.
        LOOP AT lt_family INTO DATA(ls_fam) WHERE product-batchno IS NOT INITIAL.
          DATA(ls_date) = VALUE #( lt_dates[ matnr = ls_fam-product-productno charg = ls_fam-product-batchno ] OPTIONAL ).
          IF ls_date-hsdat IS NOT INITIAL.
            lv_min_hsdat = COND #( WHEN lv_min_hsdat IS INITIAL OR ls_date-hsdat < lv_min_hsdat THEN ls_date-hsdat ELSE lv_min_hsdat ).
            lv_max_hsdat = COND #( WHEN ls_date-hsdat > lv_max_hsdat THEN ls_date-hsdat ELSE lv_max_hsdat ).
          ENDIF.
          IF ls_date-vfdat IS NOT INITIAL.
            lv_min_vfdat = COND #( WHEN lv_min_vfdat IS INITIAL OR ls_date-vfdat < lv_min_vfdat THEN ls_date-vfdat ELSE lv_min_vfdat ).
            lv_max_vfdat = COND #( WHEN ls_date-vfdat > lv_max_vfdat THEN ls_date-vfdat ELSE lv_max_vfdat ).
          ENDIF.
        ENDLOOP.

        " Label QTY (FS "Label Quantity"): lowest-level HUs of this delivery
        " containing the product, excluding packaging types Z001 / Z003.
        DATA(lv_qty) = 0.
        LOOP AT lt_huhdr INTO DATA(ls_hu)
             WHERE bottom = abap_true AND letyp <> 'Z001' AND letyp <> 'Z003'.
          IF line_exists( lt_huitm[ guid_parent = ls_hu-guid_hu
                                    qdocid      = ls_head-docid
                                    matid       = ls_item-product-productid ] ).
            lv_qty += 1.
          ENDIF.
        ENDLOOP.

        DATA(lt_batches) = VALUE string_table( FOR f IN lt_family WHERE ( product-batchno IS NOT INITIAL )
                                               ( CONV string( f-product-batchno ) ) ).
        SORT lt_batches.
        DELETE ADJACENT DUPLICATES FROM lt_batches.

        APPEND VALUE #(
          delivery               = ls_head-docno
          deliveryitem           = ls_item-itemno
          transportationunit     = ls_doc-tu_num
          warehouse              = is_sel-lgnum
          goodsissuedate         = lv_gi_date
          shiptoparty            = ls_ship-partyno
          shiptoname             = condense( |{ ls_ship-name1 } { ls_ship-name2 }| )
          shiptocountry          = ls_ship-country
          certificatenumber      = lv_cert
          material               = ls_item-product-productno
          materialdescription    = ls_item-product-product_text
          earliestproductiondate = lv_min_hsdat
          latestproductiondate   = lv_max_hsdat
          earliestexpirationdate = lv_min_vfdat
          latestexpirationdate   = lv_max_vfdat
          batches                = concat_lines_of( table = lt_batches sep = `,` )
          labelquantity          = lv_qty ) TO rt_items.
      ENDLOOP.
    ENDLOOP.

    " Post-filters that need joined data
    IF is_sel-country IS NOT INITIAL.
      DELETE rt_items WHERE shiptocountry NOT IN is_sel-country.
    ENDIF.
    SORT rt_items BY transportationunit delivery deliveryitem.
  ENDMETHOD.


  METHOD select_documents.
    " Warehouse (required) + delivery number: /SCDL/DB_PROCH_O / _PROCI_O
    SELECT DISTINCT h~docid, h~docno
      FROM /scdl/db_proch_o AS h
      INNER JOIN /scdl/db_proci_o AS i ON i~docid = h~docid
      WHERE i~lgnum = @is_sel-lgnum
        AND h~docno IN @is_sel-docno
      INTO TABLE @DATA(lt_docs).

    " TU assignment for all found deliveries (TU search or display)
    IF lt_docs IS NOT INITIAL.
      SELECT docid, tu_num
        FROM /scwm/tu_dlv
        FOR ALL ENTRIES IN @lt_docs
        WHERE docid = @lt_docs-docid
          AND lgnum = @is_sel-lgnum
        INTO TABLE @DATA(lt_tu).
      SORT lt_tu BY docid.
    ENDIF.

    LOOP AT lt_docs INTO DATA(ls_doc).
      DATA(lv_tu) = VALUE #( lt_tu[ docid = ls_doc-docid ]-tu_num OPTIONAL ).
      " TU search: keep only deliveries assigned to one of the TUs
      IF is_sel-tu IS NOT INITIAL AND ( lv_tu IS INITIAL OR lv_tu NOT IN is_sel-tu ).
        CONTINUE.
      ENDIF.
      INSERT VALUE #( docid = ls_doc-docid docno = ls_doc-docno tu_num = lv_tu ) INTO TABLE rt_docs.
    ENDLOOP.

    " Planned GI date range (TSTFR is a UTC timestamp). VERIFY: time zone.
    IF rt_docs IS NOT INITIAL AND is_sel-gi_date IS NOT INITIAL.
      DATA(ls_gi) = is_sel-gi_date[ 1 ].
      DATA(lv_from) = to_timestamp( iv_date = ls_gi-low iv_time = '000000' ).
      DATA(lv_to)   = to_timestamp( iv_date = COND #( WHEN ls_gi-high IS INITIAL THEN ls_gi-low ELSE ls_gi-high )
                                    iv_time = '235959' ).
      SELECT DISTINCT docid
        FROM /scdl/db_date
        FOR ALL ENTRIES IN @rt_docs
        WHERE docid        = @rt_docs-docid
          AND tsttype      = @c_tst_gi
          AND tst_category = @c_tst_plan
          AND tstfr BETWEEN @lv_from AND @lv_to
        INTO TABLE @DATA(lt_gi_ok).
      DELETE rt_docs WHERE docid NOT IN VALUE tt_r_docid( FOR g IN lt_gi_ok ( sign = 'I' option = 'EQ' low = g-docid ) ).
    ENDIF.

    " Ship-to party number or name
    IF rt_docs IS NOT INITIAL AND ( is_sel-ship_to IS NOT INITIAL OR is_sel-name IS NOT INITIAL ).
      SELECT DISTINCT b~docid
        FROM /scdl/db_bploc AS b
        LEFT OUTER JOIN but020 AS bp ON bp~partner = b~partyno
        LEFT OUTER JOIN adrc   AS a  ON a~addrnumber = bp~addrnumber
        FOR ALL ENTRIES IN @rt_docs
        WHERE b~docid      = @rt_docs-docid
          AND b~party_role = @c_party_shipto
          AND b~partyno   IN @is_sel-ship_to
          AND a~mc_name1  IN @is_sel-name
        INTO TABLE @DATA(lt_bp_ok).
      DELETE rt_docs WHERE docid NOT IN VALUE tt_r_docid( FOR b IN lt_bp_ok ( sign = 'I' option = 'EQ' low = b-docid ) ).
    ENDIF.
  ENDMETHOD.


  METHOD read_batch_dates.
    DATA(lt_keys) = VALUE tt_batch_date( FOR i IN it_items WHERE ( product-batchno IS NOT INITIAL )
                                         ( matnr = i-product-productno charg = i-product-batchno ) ).
    IF lt_keys IS INITIAL.
      RETURN.
    ENDIF.
    SELECT matnr, charg, hsdat, vfdat
      FROM mch1
      FOR ALL ENTRIES IN @lt_keys
      WHERE matnr = @lt_keys-matnr
        AND charg = @lt_keys-charg
      INTO TABLE @rt_date.
  ENDMETHOD.


  METHOD get_batches.
    " Uses the cache filled by get_items (same request).
    LOOP AT mt_items_cache INTO DATA(ls_parent) WHERE docno = iv_docno AND itemno = iv_itemno.
      LOOP AT mt_items_cache INTO DATA(ls_item) WHERE docid = ls_parent-docid AND product-batchno IS NOT INITIAL.
        IF ls_item-itemid = ls_parent-itemid
           OR line_exists( mt_group_cache[ docid = ls_parent-docid itemid = ls_item-itemid parent_object = ls_parent-itemid ] ).
          APPEND CONV string( ls_item-product-batchno ) TO rt_batches.
        ENDIF.
      ENDLOOP.
    ENDLOOP.
    SORT rt_batches.
    DELETE ADJACENT DUPLICATES FROM rt_batches.
  ENDMETHOD.


  METHOD get_ship_to_address.
    DATA ls_addr    TYPE bapibus1006_address.
    DATA ls_org     TYPE bapibus1006_central_organ.
    DATA lt_return  TYPE STANDARD TABLE OF bapiret2 WITH EMPTY KEY.

    CALL FUNCTION 'BAPI_BUPA_ADDRESS_GETDETAIL'
      EXPORTING businesspartner = iv_partner
      IMPORTING addressdata     = ls_addr
      TABLES    return          = lt_return.

    CALL FUNCTION 'BAPI_BUPA_CENTRAL_GETDETAIL'
      EXPORTING businesspartner         = iv_partner
      IMPORTING centraldataorganization = ls_org
      TABLES    return                  = lt_return.

    rs_address = VALUE #( name1       = ls_org-name1
                          name2       = ls_org-name2
                          house_no    = ls_addr-house_no
                          street      = ls_addr-street
                          street2     = ls_addr-str_suppl1
                          city        = ls_addr-city
                          region      = ls_addr-region
                          postal_code = ls_addr-postl_cod1
                          country     = ls_addr-country ).
  ENDMETHOD.


  METHOD get_ship_from_address.
    " Supply-chain unit of the warehouse -> location -> address (FS step 5)
    SELECT SINGLE scuguid FROM /scwm/t300_md WHERE lgnum = @iv_lgnum INTO @DATA(lv_scuguid).
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.

    TRY.
        " VERIFY: method signatures of /SCMB/CL_TMDL_MD_SERVICE on target release.
        DATA(lo_md) = NEW /scmb/cl_tmdl_md_service( ).
        lo_md->get_location( EXPORTING iv_scuguid = lv_scuguid IMPORTING ev_adrnr = DATA(lv_adrnr) ).
        lo_md->get_address_by_adrnr( EXPORTING iv_adrnr = lv_adrnr IMPORTING es_address = DATA(ls_adrc) ).
      CATCH cx_root INTO DATA(lx_md) ##CATCH_ALL.
        RAISE EXCEPTION NEW zcx_explbl( textid = zcx_explbl=>ship_from_read previous = lx_md ).
    ENDTRY.

    rs_address = VALUE #( name1       = ls_adrc-name1
                          house_no    = ls_adrc-house_num1
                          street      = ls_adrc-street
                          city        = ls_adrc-city1
                          region      = ls_adrc-region
                          postal_code = ls_adrc-post_code1
                          country     = ls_adrc-country
                          building    = ls_adrc-building ).
  ENDMETHOD.


  METHOD minus_one_working_day.
    DATA lv_calendar TYPE scal-fcalid.

    DATA(lv_werks) = get_plant( iv_lgnum ).
    SELECT SINGLE fabkl FROM t001w WHERE werks = @lv_werks INTO @lv_calendar.
    IF sy-subrc <> 0 OR lv_calendar IS INITIAL.
      RAISE EXCEPTION NEW zcx_explbl( textid = zcx_explbl=>no_factory_calendar mv_msgv1 = CONV #( iv_lgnum ) ).
    ENDIF.

    " Previous working day: step back one calendar day, then correct
    " backwards to the nearest working day ('-').
    CALL FUNCTION 'DATE_CONVERT_TO_FACTORYDATE'
      EXPORTING
        correct_option       = '-'
        date                 = CONV d( iv_date - 1 )
        factory_calendar_id  = lv_calendar
      IMPORTING
        date                 = rv_date
      EXCEPTIONS
        OTHERS               = 1.
    IF sy-subrc <> 0.
      RAISE EXCEPTION NEW zcx_explbl( textid = zcx_explbl=>no_factory_calendar mv_msgv1 = CONV #( iv_lgnum ) ).
    ENDIF.
  ENDMETHOD.


  METHOD get_plant.
    " Warehouse-to-plant configuration (FS 5 Assumptions). Falls back to the
    " warehouse number, matching the FS example 1710 = 1710.
    SELECT SINGLE werks FROM zexplbl_whpl WHERE lgnum = @iv_lgnum INTO @rv_werks.
    IF sy-subrc <> 0.
      rv_werks = iv_lgnum.
    ENDIF.
  ENDMETHOD.


  METHOD to_timestamp.
    CONVERT DATE iv_date TIME iv_time INTO TIME STAMP rv_ts TIME ZONE 'UTC'.
  ENDMETHOD.

ENDCLASS.
