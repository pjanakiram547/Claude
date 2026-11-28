@EndUserText.label : 'RA-094 Export label printers per plant and print type'
@AbapCatalog.enhancement.category : #NOT_EXTENSIBLE
@AbapCatalog.tableCategory : #TRANSPARENT
@AbapCatalog.deliveryClass : #C
@AbapCatalog.dataMaintenance : #ALLOWED
define table zexplbl_prn {
  key client     : abap.clnt not null;
  @EndUserText.label : 'Warehouse Number (Plant)'
  key zlgnum     : /scwm/lgnum not null;
  @EndUserText.label : 'Print Type (01 USDA Stamp, 02 Multilingual Label)'
  key zptype     : zexplbl_ptype not null;
  @EndUserText.label : 'Printer Name'
  key zprntn     : zexplbl_prntn not null;
  @EndUserText.label : 'Default printer for plant/print type'
  is_default     : abap_boolean;
}
