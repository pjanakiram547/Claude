"! <p class="shorttext synchronized">RA-094 JSON request builder (USDA / Bilingual)</p>
"! Builds one JSON request per selected product row: common envelope
"! (FS "JSON request envelope and integration") plus the action-specific
"! body (FS "USDA Label payload" / "Bilingual Label payload").
CLASS zcl_explbl_payload DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS:
      c_usda      TYPE string VALUE `USDA_STAMP`,
      c_bilingual TYPE string VALUE `BILINGUAL_LABEL`.

    TYPES:
      BEGIN OF ty_envelope,
        request_id          TYPE string,
        parent_request_id   TYPE string,
        timestamp_utc       TYPE string,
        source_system       TYPE string,
        user_id             TYPE string,
        action_name         TYPE string,
        label_type          TYPE string,
        plant               TYPE string,
        warehouse           TYPE string,
        printer_name        TYPE string,
        transportation_unit TYPE string,
        label_quantity      TYPE i,
        item_sequence       TYPE i,
      END OF ty_envelope.

    "! @parameter is_param    | action parameter (selected row, printer, quantity)
    "! @parameter is_item     | product row read from ZCL_EXPLBL_DATA
    "! @parameter it_batches  | distinct sorted batches
    "! @parameter is_ship_from| plant address (BUILDING = establishment number)
    "! @parameter is_ship_to  | ship-to name / address
    "! @parameter iv_slaughter_from | earliest production date - 1 working day
    "! @parameter iv_slaughter_to   | latest production date - 1 working day
    METHODS build
      IMPORTING is_param          TYPE za_explbl_printparam
                iv_request_id     TYPE sysuuid_x16
                is_item           TYPE zc_explbl_item
                it_batches        TYPE string_table
                is_ship_from      TYPE zcl_explbl_data=>ty_address OPTIONAL
                is_ship_to        TYPE zcl_explbl_data=>ty_address OPTIONAL
                iv_slaughter_from TYPE d OPTIONAL
                iv_slaughter_to   TYPE d OPTIONAL
      RETURNING VALUE(rv_json)    TYPE string.

  PRIVATE SECTION.
    TYPES:
      BEGIN OF ty_usda,
        outbound_delivery        TYPE string,
        batches                  TYPE string_table,
        certificate_number       TYPE string,
        earliest_production_date TYPE string,
        latest_production_date   TYPE string,
        earliest_expiration_date TYPE string,
        latest_expiration_date   TYPE string,
        country                  TYPE string,
      END OF ty_usda,
      BEGIN OF ty_bilingual,
        ship_from_plant_name     TYPE string,
        ship_from_address        TYPE string,
        establishment_number     TYPE string,
        product_id               TYPE string,
        description              TYPE string,
        earliest_production_date TYPE string,
        latest_production_date   TYPE string,
        earliest_prod_minus1     TYPE string,
        latest_prod_minus1       TYPE string,
        earliest_expiration_date TYPE string,
        latest_expiration_date   TYPE string,
        batches                  TYPE string_table,
        ship_to_name             TYPE string,
        ship_to_address          TYPE string,
      END OF ty_bilingual.

    METHODS iso_date
      IMPORTING iv_date       TYPE d
      RETURNING VALUE(rv_iso) TYPE string.

    METHODS format_address
      IMPORTING is_address     TYPE zcl_explbl_data=>ty_address
      RETURNING VALUE(rv_text) TYPE string.

    METHODS uuid_c36
      IMPORTING iv_uuid        TYPE sysuuid_x16
      RETURNING VALUE(rv_uuid) TYPE string.
ENDCLASS.


CLASS zcl_explbl_payload IMPLEMENTATION.

  METHOD build.
    DATA lv_ts TYPE timestamp.
    GET TIME STAMP FIELD lv_ts.

    DATA(ls_env) = VALUE ty_envelope(
      request_id          = uuid_c36( iv_request_id )
      parent_request_id   = COND #( WHEN is_param-parentrequestid IS NOT INITIAL THEN uuid_c36( is_param-parentrequestid ) )
      timestamp_utc       = |{ lv_ts TIMESTAMP = ISO }Z|
      source_system       = |{ sy-sysid }CLNT{ sy-mandt }|
      user_id             = sy-uname
      action_name         = COND #( WHEN is_param-labeltype = c_usda THEN `PRINT_USDA_STAMPS` ELSE `PRINT_BILINGUAL_LABELS` )
      label_type          = is_param-labeltype
      plant               = is_param-plant
      warehouse           = is_item-warehouse
      printer_name        = is_param-printername
      transportation_unit = is_item-transportationunit
      label_quantity      = is_param-labelquantity
      item_sequence       = is_param-itemsequence ).

    " Exact JSON names (FS); ABAP names are limited to 30 characters.
    DATA(lt_names) = VALUE /ui2/cl_json=>name_mappings(
      ( abap = `REQUEST_ID`           json = `RequestID` )
      ( abap = `PARENT_REQUEST_ID`    json = `ParentRequestID` )
      ( abap = `TIMESTAMP_UTC`        json = `TimestampUTC` )
      ( abap = `SOURCE_SYSTEM`        json = `SourceSystem` )
      ( abap = `USER_ID`              json = `UserID` )
      ( abap = `ACTION_NAME`          json = `ActionName` )
      ( abap = `LABEL_TYPE`           json = `LabelType` )
      ( abap = `PLANT`                json = `Plant` )
      ( abap = `WAREHOUSE`            json = `Warehouse` )
      ( abap = `PRINTER_NAME`         json = `PrinterName` )
      ( abap = `TRANSPORTATION_UNIT`  json = `TransportationUnit` )
      ( abap = `LABEL_QUANTITY`       json = `LabelQuantity` )
      ( abap = `ITEM_SEQUENCE`        json = `ItemSequence` )
      ( abap = `USDA_LABEL`           json = `usdaLabel` )
      ( abap = `BILINGUAL_LABEL`      json = `bilingualLabel` )
      ( abap = `EARLIEST_PROD_MINUS1` json = `earliestProductionDateMinus1WorkingDay` )
      ( abap = `LATEST_PROD_MINUS1`   json = `latestProductionDateMinus1WorkingDay` )
      ( abap = `PRODUCT_ID`           json = `productID` ) ).

    IF is_param-labeltype = c_usda.
      TYPES: BEGIN OF ty_usda_req.
               INCLUDE TYPE ty_envelope.
      TYPES:   usda_label TYPE ty_usda,
             END OF ty_usda_req.
      DATA(ls_usda) = VALUE ty_usda_req(
        BASE CORRESPONDING #( ls_env )
        usda_label = VALUE #(
          outbound_delivery        = is_item-delivery
          batches                  = it_batches
          certificate_number       = is_item-certificatenumber
          earliest_production_date = iso_date( is_item-earliestproductiondate )
          latest_production_date   = iso_date( is_item-latestproductiondate )
          earliest_expiration_date = iso_date( is_item-earliestexpirationdate )
          latest_expiration_date   = iso_date( is_item-latestexpirationdate )
          country                  = is_item-shiptocountry ) ).
      rv_json = /ui2/cl_json=>serialize( data          = ls_usda
                                         pretty_name   = /ui2/cl_json=>pretty_mode-camel_case
                                         name_mappings = lt_names ).
    ELSE.
      TYPES: BEGIN OF ty_bil_req.
               INCLUDE TYPE ty_envelope.
      TYPES:   bilingual_label TYPE ty_bilingual,
             END OF ty_bil_req.
      DATA(ls_bil) = VALUE ty_bil_req(
        BASE CORRESPONDING #( ls_env )
        bilingual_label = VALUE #(
          ship_from_plant_name     = is_ship_from-name1
          ship_from_address        = format_address( is_ship_from )
          establishment_number     = is_ship_from-building
          product_id               = is_item-material
          description              = is_item-materialdescription
          earliest_production_date = iso_date( is_item-earliestproductiondate )
          latest_production_date   = iso_date( is_item-latestproductiondate )
          earliest_prod_minus1     = iso_date( iv_slaughter_from )
          latest_prod_minus1       = iso_date( iv_slaughter_to )
          earliest_expiration_date = iso_date( is_item-earliestexpirationdate )
          latest_expiration_date   = iso_date( is_item-latestexpirationdate )
          batches                  = it_batches
          ship_to_name             = condense( |{ is_ship_to-name1 } { is_ship_to-name2 }| )
          ship_to_address          = format_address( is_ship_to ) ) ).
      rv_json = /ui2/cl_json=>serialize( data          = ls_bil
                                         pretty_name   = /ui2/cl_json=>pretty_mode-camel_case
                                         name_mappings = lt_names ).
    ENDIF.
  ENDMETHOD.


  METHOD iso_date.
    rv_iso = COND #( WHEN iv_date IS NOT INITIAL THEN |{ iv_date DATE = ISO }| ).
  ENDMETHOD.


  METHOD format_address.
    " Street line, supplement, city, region + postal code, country
    DATA(lt_parts) = VALUE string_table(
      ( condense( |{ is_address-house_no } { is_address-street }| ) )
      ( is_address-street2 )
      ( is_address-city )
      ( condense( |{ is_address-region } { is_address-postal_code }| ) )
      ( is_address-country ) ).
    DELETE lt_parts WHERE table_line IS INITIAL.
    rv_text = concat_lines_of( table = lt_parts sep = `, ` ).
  ENDMETHOD.


  METHOD uuid_c36.
    TRY.
        rv_uuid = to_lower( cl_system_uuid=>convert_uuid_x16_static( iv_uuid ) ).
        rv_uuid = |{ rv_uuid(8) }-{ rv_uuid+8(4) }-{ rv_uuid+12(4) }-{ rv_uuid+16(4) }-{ rv_uuid+20(12) }|.
      CATCH cx_uuid_error.
        rv_uuid = |{ iv_uuid }|.
    ENDTRY.
  ENDMETHOD.

ENDCLASS.
