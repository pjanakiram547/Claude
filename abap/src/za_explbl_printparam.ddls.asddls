@EndUserText.label: 'RA-094 Parameter of action submitPrint'
define abstract entity ZA_EXPLBL_PrintParam
{
  LabelType          : abap.char(20);  // USDA_STAMP | BILINGUAL_LABEL
  Plant              : abap.char(4);
  PrinterName        : abap.char(16);
  TransportationUnit : abap.char(18);
  Delivery           : abap.char(35);
  DeliveryItem       : abap.char(10);
  Material           : abap.char(40);
  LabelQuantity      : abap.int4;
  DefaultQuantity    : abap.int4;
  ItemSequence       : abap.int4;
  ParentRequestId    : sysuuid_x16;    // set on controlled retry
}
