@EndUserText.label : 'RA-094 Warehouse to plant mapping (default plant, calendar)'
@AbapCatalog.enhancement.category : #NOT_EXTENSIBLE
@AbapCatalog.tableCategory : #TRANSPARENT
@AbapCatalog.deliveryClass : #C
@AbapCatalog.dataMaintenance : #ALLOWED
define table zexplbl_whpl {
  key client : abap.clnt not null;
  key lgnum  : /scwm/lgnum not null;
  werks      : werks_d not null;
}
