"! <p class="shorttext synchronized">RA-094 SAP Integration Suite client (to BarTender)</p>
"! Posts one JSON request to the Integration Suite iFlow through RFC
"! destination ZEXPLBL_CPI (type G, authentication maintained in SM59).
"! The iFlow validates/transforms the request to the BarTender contract
"! and answers synchronously with the BarTender acknowledgement.
CLASS zcl_explbl_cpi_client DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    CONSTANTS c_destination TYPE rfcdest VALUE 'ZEXPLBL_CPI'.

    TYPES:
      BEGIN OF ty_result,
        status         TYPE zexplbl_log-status,   " Accepted | Completed | Failed
        correlation_id TYPE zexplbl_log-correlation_id,
        message        TYPE zexplbl_log-message,
      END OF ty_result.

    METHODS send
      IMPORTING iv_request_id    TYPE string
                iv_payload       TYPE string
      RETURNING VALUE(rs_result) TYPE ty_result.
ENDCLASS.


CLASS zcl_explbl_cpi_client IMPLEMENTATION.

  METHOD send.
    DATA lo_http TYPE REF TO if_http_client.

    cl_http_client=>create_by_destination(
      EXPORTING  destination = c_destination
      IMPORTING  client      = lo_http
      EXCEPTIONS OTHERS      = 1 ).
    IF sy-subrc <> 0.
      rs_result = VALUE #( status = 'Failed' message = |Destination { c_destination } is not available| ).
      RETURN.
    ENDIF.

    lo_http->request->set_method( if_http_request=>co_request_method_post ).
    lo_http->request->set_content_type( 'application/json; charset=utf-8' ).
    lo_http->request->set_header_field( name = 'X-Request-ID' value = iv_request_id ).
    lo_http->request->set_cdata( iv_payload ).

    lo_http->send( EXCEPTIONS OTHERS = 1 ).
    IF sy-subrc = 0.
      lo_http->receive( EXCEPTIONS OTHERS = 1 ).
    ENDIF.
    IF sy-subrc <> 0.
      lo_http->get_last_error( IMPORTING message = DATA(lv_error) ).
      lo_http->close( ).
      rs_result = VALUE #( status = 'Failed' message = |Integration Suite unavailable: { lv_error }| ).
      RETURN.
    ENDIF.

    lo_http->response->get_status( IMPORTING code = DATA(lv_code) reason = DATA(lv_reason) ).
    " Integration Suite returns the message processing log ID in this header.
    rs_result-correlation_id = lo_http->response->get_header_field( 'SAP_MessageProcessingLogID' ).
    DATA(lv_body) = lo_http->response->get_cdata( ).
    lo_http->close( ).

    " Expected iFlow response: { "status": "COMPLETED|ACCEPTED|FAILED", "message": "..." }
    TYPES: BEGIN OF ty_ack,
             status  TYPE string,
             message TYPE string,
           END OF ty_ack.
    DATA ls_ack TYPE ty_ack.
    /ui2/cl_json=>deserialize( EXPORTING json = lv_body CHANGING data = ls_ack ).

    IF lv_code BETWEEN 200 AND 299 AND to_upper( ls_ack-status ) <> 'FAILED'.
      rs_result-status  = COND #( WHEN to_upper( ls_ack-status ) = 'COMPLETED' THEN 'Completed' ELSE 'Accepted' ).
      rs_result-message = COND #( WHEN ls_ack-message IS NOT INITIAL THEN ls_ack-message ELSE |HTTP { lv_code } { lv_reason }| ).
    ELSE.
      rs_result-status  = 'Failed'.
      rs_result-message = COND #( WHEN ls_ack-message IS NOT INITIAL THEN ls_ack-message ELSE |HTTP { lv_code } { lv_reason }| ).
    ENDIF.
  ENDMETHOD.

ENDCLASS.
