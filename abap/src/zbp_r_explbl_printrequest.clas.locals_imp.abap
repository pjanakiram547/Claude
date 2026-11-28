*"* RA-094 behavior implementation: action submitPrint + unmanaged save
CLASS lhc_printrequest DEFINITION INHERITING FROM cl_abap_behavior_handler.
  PRIVATE SECTION.
    CONSTANTS:
      c_msgid      TYPE symsgid VALUE 'ZEXPLBL',
      c_ptype_usda TYPE zexplbl_ptype VALUE '01',
      c_ptype_bil  TYPE zexplbl_ptype VALUE '02',
      c_actvt_disp TYPE activ_auth VALUE '03',
      c_actvt_exec TYPE activ_auth VALUE '16'.

    METHODS get_global_authorizations FOR GLOBAL AUTHORIZATION
      IMPORTING REQUEST requested_authorizations FOR PrintRequest RESULT result.

    METHODS submitprint FOR MODIFY
      IMPORTING keys FOR ACTION PrintRequest~submitPrint RESULT result.

    "! Adds a T100 message from class ZEXPLBL to FAILED/REPORTED for one action call.
    METHODS reject
      IMPORTING iv_cid    TYPE abp_behv_cid
                iv_msgno  TYPE symsgno
                iv_v1     TYPE simple OPTIONAL
                iv_v2     TYPE simple OPTIONAL
      CHANGING  cs_failed   TYPE RESPONSE FOR FAILED EARLY zr_explbl_printrequest
                cs_reported TYPE RESPONSE FOR REPORTED EARLY zr_explbl_printrequest.
ENDCLASS.


CLASS lhc_printrequest IMPLEMENTATION.

  METHOD get_global_authorizations.
    " Print authorization is separate from display (FS 7): ACTVT 16 for any
    " warehouse here; the warehouse / print-type check is done per request.
    IF requested_authorizations-%action-submitprint = if_abap_behv=>mk-on.
      AUTHORITY-CHECK OBJECT 'ZEXPLBL_PR'
        ID 'ACTVT'      FIELD c_actvt_exec
        ID '/SCWM/LGNU' DUMMY
        ID 'ZEXPLBL_PT' DUMMY.
      result-%action-submitprint = COND #( WHEN sy-subrc = 0 THEN if_abap_behv=>auth-allowed
                                           ELSE if_abap_behv=>auth-unauthorized ).
    ENDIF.
  ENDMETHOD.


  METHOD submitprint.
    DATA lt_create TYPE TABLE FOR CREATE zr_explbl_printrequest.
    DATA(lo_data)    = NEW zcl_explbl_data( ).
    DATA(lo_payload) = NEW zcl_explbl_payload( ).

    LOOP AT keys INTO DATA(ls_key).
      DATA(ls_par) = ls_key-%param.
      DATA(lv_ptype) = SWITCH zexplbl_ptype( ls_par-labeltype
                                             WHEN zcl_explbl_payload=>c_usda      THEN c_ptype_usda
                                             WHEN zcl_explbl_payload=>c_bilingual THEN c_ptype_bil ).
      IF lv_ptype IS INITIAL.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '011' iv_v1 = ls_par-labeltype
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.

      " Print authorization for plant and print type
      AUTHORITY-CHECK OBJECT 'ZEXPLBL_PR'
        ID 'ACTVT'      FIELD c_actvt_exec
        ID '/SCWM/LGNU' FIELD ls_par-plant
        ID 'ZEXPLBL_PT' FIELD lv_ptype.
      IF sy-subrc <> 0.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '004' iv_v1 = ls_par-plant
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.

      " ---- Consistency checks (FS 12.6), repeated server-side
      IF ls_par-labelquantity <= 0.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '012' iv_v1 = ls_par-material
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.

      SELECT SINGLE @abap_true FROM zexplbl_prn
        WHERE zlgnum = @ls_par-plant AND zptype = @lv_ptype AND zprntn = @ls_par-printername
        INTO @DATA(lv_printer_ok).
      IF lv_printer_ok <> abap_true.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '014' iv_v1 = ls_par-printername iv_v2 = ls_par-plant
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.

      " Re-read the row from EWM (never trust client values for print content).
      " The delivery's own warehouse is found from the delivery number.
      SELECT SINGLE i~lgnum FROM /scdl/db_proch_o AS h
        INNER JOIN /scdl/db_proci_o AS i ON i~docid = h~docid
        WHERE h~docno = @ls_par-delivery
        INTO @DATA(lv_lgnum).

      TRY.
          DATA(lt_items) = lo_data->get_items( VALUE #( lgnum = lv_lgnum
                                                        docno = VALUE #( ( sign = 'I' option = 'EQ' low = ls_par-delivery ) ) ) ).
        CATCH zcx_explbl.
          CLEAR lt_items.
      ENDTRY.
      DATA(ls_item) = VALUE #( lt_items[ delivery = ls_par-delivery deliveryitem = ls_par-deliveryitem ] OPTIONAL ).
      IF ls_item IS INITIAL.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '010' iv_v1 = ls_par-delivery iv_v2 = ls_par-deliveryitem
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.

      IF lv_ptype = c_ptype_usda AND condense( ls_item-certificatenumber ) IS INITIAL.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '015' iv_v1 = ls_item-delivery
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.
      IF ls_item-earliestproductiondate IS INITIAL OR ls_item-latestproductiondate IS INITIAL
         OR ls_item-earliestexpirationdate IS INITIAL OR ls_item-latestexpirationdate IS INITIAL.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '016' iv_v1 = ls_item-delivery iv_v2 = ls_item-material
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.
      IF ls_item-earliestproductiondate > ls_item-latestproductiondate
         OR ls_item-earliestexpirationdate > ls_item-latestexpirationdate.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '017' iv_v1 = ls_item-delivery iv_v2 = ls_item-material
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.
      IF ls_item-shiptocountry IS INITIAL.
        reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '019' iv_v1 = ls_item-delivery
                CHANGING cs_failed = failed cs_reported = reported ).
        CONTINUE.
      ENDIF.

      " ---- Bilingual-only data
      DATA ls_ship_from TYPE zcl_explbl_data=>ty_address.
      DATA ls_ship_to   TYPE zcl_explbl_data=>ty_address.
      DATA lv_sl_from   TYPE d.
      DATA lv_sl_to     TYPE d.
      CLEAR: ls_ship_from, ls_ship_to, lv_sl_from, lv_sl_to.
      IF lv_ptype = c_ptype_bil.
        TRY.
            ls_ship_from = lo_data->get_ship_from_address( CONV #( ls_par-plant ) ).
            lv_sl_from   = lo_data->minus_one_working_day( iv_date = ls_item-earliestproductiondate iv_lgnum = CONV #( ls_par-plant ) ).
            lv_sl_to     = lo_data->minus_one_working_day( iv_date = ls_item-latestproductiondate iv_lgnum = CONV #( ls_par-plant ) ).
          CATCH zcx_explbl INTO DATA(lx_bil).
            APPEND VALUE #( %cid = ls_key-%cid %msg = lx_bil ) TO reported-printrequest.
            APPEND VALUE #( %cid = ls_key-%cid %fail-cause = if_abap_behv=>cause-unspecific ) TO failed-printrequest.
            CONTINUE.
        ENDTRY.
        IF ls_ship_from-building IS INITIAL.
          reject( EXPORTING iv_cid = ls_key-%cid iv_msgno = '018' iv_v1 = ls_par-plant
                  CHANGING cs_failed = failed cs_reported = reported ).
          CONTINUE.
        ENDIF.
        ls_ship_to = lo_data->get_ship_to_address( CONV #( ls_item-shiptoparty ) ).
      ENDIF.

      " ---- Build JSON and buffer the log entry (status New). The
      "      Integration Suite call happens in the save sequence.
      DATA(lv_request_id) = cl_system_uuid=>create_uuid_x16_static( ).
      DATA(lv_json) = lo_payload->build(
        is_param          = ls_par
        iv_request_id     = lv_request_id
        is_item           = ls_item
        it_batches        = lo_data->get_batches( iv_docno = CONV #( ls_item-delivery ) iv_itemno = ls_item-deliveryitem )
        is_ship_from      = ls_ship_from
        is_ship_to        = ls_ship_to
        iv_slaughter_from = lv_sl_from
        iv_slaughter_to   = lv_sl_to ).

      APPEND VALUE #(
        %cid               = ls_key-%cid
        RequestId          = lv_request_id
        ParentRequestId    = ls_par-parentrequestid
        LabelType          = ls_par-labeltype
        Plant              = ls_par-plant
        Warehouse          = ls_item-warehouse
        PrinterName        = ls_par-printername
        TransportationUnit = ls_item-transportationunit
        Delivery           = ls_item-delivery
        DeliveryItem       = ls_item-deliveryitem
        Material           = ls_item-material
        LabelQuantity      = ls_par-labelquantity      " override is logged, never written to EWM
        DefaultQuantity    = ls_item-labelquantity
        ItemSequence       = ls_par-itemsequence
        Status             = 'New'
        Payload            = lv_json
        %control = VALUE #( RequestId = if_abap_behv=>mk-on ParentRequestId = if_abap_behv=>mk-on
                            LabelType = if_abap_behv=>mk-on Plant = if_abap_behv=>mk-on
                            Warehouse = if_abap_behv=>mk-on PrinterName = if_abap_behv=>mk-on
                            TransportationUnit = if_abap_behv=>mk-on Delivery = if_abap_behv=>mk-on
                            DeliveryItem = if_abap_behv=>mk-on Material = if_abap_behv=>mk-on
                            LabelQuantity = if_abap_behv=>mk-on DefaultQuantity = if_abap_behv=>mk-on
                            ItemSequence = if_abap_behv=>mk-on Status = if_abap_behv=>mk-on
                            Payload = if_abap_behv=>mk-on ) ) TO lt_create.
    ENDLOOP.

    IF lt_create IS INITIAL.
      RETURN.
    ENDIF.

    MODIFY ENTITIES OF zr_explbl_printrequest IN LOCAL MODE
      ENTITY PrintRequest
      CREATE FROM lt_create
      MAPPED DATA(ls_mapped)
      FAILED DATA(ls_failed)
      REPORTED DATA(ls_reported).

    result = VALUE #( FOR c IN lt_create
                      ( %cid   = c-%cid
                        %param = CORRESPONDING #( c ) ) ).
  ENDMETHOD.


  METHOD reject.
    APPEND VALUE #( %cid = iv_cid %fail-cause = if_abap_behv=>cause-unspecific ) TO cs_failed-printrequest.
    APPEND VALUE #( %cid = iv_cid
                    %msg = new_message( id       = c_msgid
                                        number   = iv_msgno
                                        severity = if_abap_behv_message=>severity-error
                                        v1       = iv_v1
                                        v2       = iv_v2 ) ) TO cs_reported-printrequest.
  ENDMETHOD.

ENDCLASS.


CLASS lsc_zr_explbl_printrequest DEFINITION INHERITING FROM cl_abap_behavior_saver.
  PROTECTED SECTION.
    METHODS save_modified REDEFINITION.
ENDCLASS.


CLASS lsc_zr_explbl_printrequest IMPLEMENTATION.

  METHOD save_modified.
    " Each new request: call Integration Suite -> BarTender, then persist the
    " log row with the outcome. A failed call is logged (status Failed) and
    " can be retried from the app, referencing the original RequestID.
    DATA(lo_cpi) = NEW zcl_explbl_cpi_client( ).
    DATA lv_ts TYPE timestampl.

    LOOP AT create-printrequest INTO DATA(ls_new).
      DATA(ls_log) = CORRESPONDING zexplbl_log( ls_new MAPPING FROM ENTITY ).
      DATA(lv_req) = to_lower( cl_system_uuid=>convert_uuid_x16_static( ls_log-request_id ) ).
      DATA(ls_res) = lo_cpi->send( iv_request_id = lv_req iv_payload = ls_log-payload ).

      GET TIME STAMP FIELD lv_ts.
      ls_log-status             = ls_res-status.
      ls_log-correlation_id     = ls_res-correlation_id.
      ls_log-message            = ls_res-message.
      ls_log-created_by         = sy-uname.
      ls_log-created_at         = lv_ts.
      ls_log-last_changed_at    = lv_ts.
      ls_log-local_last_changed = lv_ts.
      INSERT zexplbl_log FROM @ls_log.

      " Technical details go to the application log (object ZEXPLBL).
      IF ls_res-status = 'Failed'.
        TRY.
            DATA(lo_bal) = cl_bali_log=>create_with_header(
              cl_bali_header_setter=>create( object = 'ZEXPLBL' subobject = 'PRINT' external_id = CONV #( lv_req ) ) ).
            lo_bal->add_item( cl_bali_free_text_setter=>create( severity = if_bali_constants=>c_severity_error
                                                                text     = CONV #( ls_res-message ) ) ).
            cl_bali_log_db=>get_instance( )->save_log( log = lo_bal assign_to_current_appl_job = abap_false ).
          CATCH cx_bali_runtime.
            " Logging must never block the print log.
        ENDTRY.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

ENDCLASS.
