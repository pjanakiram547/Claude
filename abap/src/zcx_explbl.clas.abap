"! <p class="shorttext synchronized">RA-094 Export label printing exception</p>
"! Texts are in message class ZEXPLBL (see abap/README.md).
CLASS zcx_explbl DEFINITION
  PUBLIC
  INHERITING FROM cx_static_check
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    INTERFACES if_t100_message.
    INTERFACES if_t100_dyn_msg.

    CONSTANTS:
      BEGIN OF delivery_read,
        msgid TYPE symsgid VALUE 'ZEXPLBL', msgno TYPE symsgno VALUE '001',
        attr1 TYPE scx_attrname VALUE '', attr2 TYPE scx_attrname VALUE '',
        attr3 TYPE scx_attrname VALUE '', attr4 TYPE scx_attrname VALUE '',
      END OF delivery_read,
      BEGIN OF ship_from_read,
        msgid TYPE symsgid VALUE 'ZEXPLBL', msgno TYPE symsgno VALUE '002',
        attr1 TYPE scx_attrname VALUE '', attr2 TYPE scx_attrname VALUE '',
        attr3 TYPE scx_attrname VALUE '', attr4 TYPE scx_attrname VALUE '',
      END OF ship_from_read,
      BEGIN OF no_factory_calendar,
        msgid TYPE symsgid VALUE 'ZEXPLBL', msgno TYPE symsgno VALUE '003',
        attr1 TYPE scx_attrname VALUE 'MV_MSGV1', attr2 TYPE scx_attrname VALUE '',
        attr3 TYPE scx_attrname VALUE '', attr4 TYPE scx_attrname VALUE '',
      END OF no_factory_calendar,
      BEGIN OF not_authorized,
        msgid TYPE symsgid VALUE 'ZEXPLBL', msgno TYPE symsgno VALUE '004',
        attr1 TYPE scx_attrname VALUE 'MV_MSGV1', attr2 TYPE scx_attrname VALUE '',
        attr3 TYPE scx_attrname VALUE '', attr4 TYPE scx_attrname VALUE '',
      END OF not_authorized.

    DATA mv_msgv1 TYPE symsgv READ-ONLY.

    METHODS constructor
      IMPORTING textid   LIKE if_t100_message=>t100key OPTIONAL
                previous LIKE previous OPTIONAL
                mv_msgv1 TYPE symsgv OPTIONAL.
ENDCLASS.


CLASS zcx_explbl IMPLEMENTATION.
  METHOD constructor ##ADT_SUPPRESS_GENERATION.
    super->constructor( previous = previous ).
    me->mv_msgv1 = mv_msgv1.
    CLEAR me->textid.
    if_t100_message~t100key = COND #( WHEN textid IS INITIAL THEN if_t100_message=>default_textid ELSE textid ).
  ENDMETHOD.
ENDCLASS.
