@EndUserText.label : 'RA-094 Label print request log'
@AbapCatalog.enhancement.category : #NOT_EXTENSIBLE
@AbapCatalog.tableCategory : #TRANSPARENT
@AbapCatalog.deliveryClass : #A
@AbapCatalog.dataMaintenance : #RESTRICTED
define table zexplbl_log {
  key client         : abap.clnt not null;
  key request_id     : sysuuid_x16 not null;
  parent_request_id  : sysuuid_x16;
  label_type         : abap.char(20);
  plant              : /scwm/lgnum;
  warehouse          : /scwm/lgnum;
  printer_name       : zexplbl_prntn;
  transport_unit     : abap.char(18);
  delivery           : abap.char(35);
  delivery_item      : abap.char(10);
  product            : abap.char(40);
  label_qty          : abap.int4;
  default_qty        : abap.int4;
  item_sequence      : abap.int4;
  status             : abap.char(10);
  correlation_id     : abap.char(60);
  message            : abap.char(255);
  payload            : abap.string(0);
  created_by         : abp_creation_user;
  created_at         : abp_creation_tstmpl;
  last_changed_at    : abp_lastchange_tstmpl;
  local_last_changed : abp_locinst_lastchange_tstmpl;
}
