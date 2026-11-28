"! <p class="shorttext synchronized">RA-094 Query provider for custom entity ZC_EXPLBL_ITEM</p>
"! Translates the OData $filter of the Fiori app into the FS selection,
"! checks warehouse display authorization and returns the product rows.
CLASS zcl_explbl_item_query DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    INTERFACES if_rap_query_provider.

  PRIVATE SECTION.
    METHODS to_selection
      IMPORTING it_ranges     TYPE if_rap_query_filter=>tt_name_range_pairs
      RETURNING VALUE(rs_sel) TYPE zcl_explbl_data=>ty_selection
      RAISING   cx_rap_query_prov_not_impl.
ENDCLASS.


CLASS zcl_explbl_item_query IMPLEMENTATION.

  METHOD if_rap_query_provider~select.
    DATA lt_items TYPE zcl_explbl_data=>tt_item.

    TRY.
        DATA(ls_sel) = to_selection( io_request->get_filter( )->get_as_ranges( ) ).
      CATCH cx_rap_query_filter_no_range INTO DATA(lx_filter).
        RAISE EXCEPTION NEW cx_rap_query_prov_not_impl( previous = lx_filter ).
    ENDTRY.

    " FS 12.8: warehouse required; no unrestricted history search.
    IF ls_sel-lgnum IS INITIAL
       OR ( ls_sel-tu IS INITIAL AND ls_sel-docno IS INITIAL AND ls_sel-gi_date IS INITIAL ).
      RAISE EXCEPTION NEW cx_rap_query_prov_not_impl( ).
    ENDIF.

    " Display authorization for the warehouse (custom object ZEXPLBL_PR, ACTVT 03)
    AUTHORITY-CHECK OBJECT 'ZEXPLBL_PR'
      ID 'ACTVT'      FIELD '03'
      ID '/SCWM/LGNU' FIELD ls_sel-lgnum
      ID 'ZEXPLBL_PT' DUMMY.
    IF sy-subrc = 0 AND io_request->is_data_requested( ).
      TRY.
          lt_items = NEW zcl_explbl_data( )->get_items( ls_sel ).
        CATCH zcx_explbl INTO DATA(lx_data).
          RAISE EXCEPTION NEW cx_rap_query_prov_not_impl( previous = lx_data ).
      ENDTRY.
    ENDIF.

    " Sorting requested by the client (default order is TU / delivery / item)
    DATA(lt_sort) = io_request->get_sort_elements( ).
    IF lt_sort IS NOT INITIAL.
      DATA(lt_otab) = VALUE abap_sortorder_tab( FOR s IN lt_sort ( name = s-element_name descending = s-descending ) ).
      SORT lt_items BY (lt_otab).
    ENDIF.

    IF io_request->is_total_numb_of_rec_requested( ).
      io_response->set_total_number_of_records( lines( lt_items ) ).
    ENDIF.

    IF io_request->is_data_requested( ).
      DATA(lv_offset) = io_request->get_paging( )->get_offset( ).
      DATA(lv_size)   = io_request->get_paging( )->get_page_size( ).
      DATA(lv_max)    = COND i( WHEN lv_size = if_rap_query_paging=>page_size_unlimited THEN lines( lt_items ) ELSE lv_size ).
      DATA lt_page TYPE zcl_explbl_data=>tt_item.
      LOOP AT lt_items INTO DATA(ls_item) FROM lv_offset + 1 TO lv_offset + lv_max.
        APPEND ls_item TO lt_page.
      ENDLOOP.
      io_response->set_data( lt_page ).
    ENDIF.
  ENDMETHOD.


  METHOD to_selection.
    LOOP AT it_ranges INTO DATA(ls_range).
      CASE ls_range-name.
        WHEN 'WAREHOUSE'.
          rs_sel-lgnum = VALUE #( ls_range-range[ 1 ]-low OPTIONAL ).
        WHEN 'TRANSPORTATIONUNIT'.
          rs_sel-tu = CORRESPONDING #( ls_range-range ).
        WHEN 'DELIVERY'.
          rs_sel-docno = CORRESPONDING #( ls_range-range ).
        WHEN 'GOODSISSUEDATE'.
          " ge/le arrive as two single-sided ranges; merge into one BT range.
          DATA(lv_low)  = VALUE #( ls_range-range[ option = 'GE' ]-low OPTIONAL ).
          DATA(lv_high) = VALUE #( ls_range-range[ option = 'LE' ]-low OPTIONAL ).
          IF lv_low IS NOT INITIAL OR lv_high IS NOT INITIAL.
            rs_sel-gi_date = VALUE #( ( sign = 'I' option = 'BT'
                                        low  = COND #( WHEN lv_low IS INITIAL THEN lv_high ELSE lv_low )
                                        high = COND #( WHEN lv_high IS INITIAL THEN lv_low ELSE lv_high ) ) ).
          ENDIF.
        WHEN 'SHIPTOCOUNTRY'.
          rs_sel-country = CORRESPONDING #( ls_range-range ).
        WHEN 'SHIPTOPARTY'.
          rs_sel-ship_to = VALUE #( FOR r IN ls_range-range
                                    ( sign = r-sign option = r-option low = |{ r-low ALPHA = IN WIDTH = 10 }| ) ).
        WHEN 'SHIPTONAME'.
          " contains() arrives as CP *x*; ADRC-MC_NAME1 is upper case.
          rs_sel-name = VALUE #( FOR r IN ls_range-range ( sign = r-sign option = r-option low = to_upper( r-low ) ) ).
        WHEN OTHERS.
          RAISE EXCEPTION NEW cx_rap_query_prov_not_impl( ).
      ENDCASE.
    ENDLOOP.
  ENDMETHOD.

ENDCLASS.
