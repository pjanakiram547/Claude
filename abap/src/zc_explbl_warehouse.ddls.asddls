@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'RA-094 Warehouse / plant value help'
@ObjectModel.dataCategory: #VALUE_HELP
define view entity ZC_EXPLBL_Warehouse
  as select from    /scwm/t300  as w
    left outer join /scwm/t300t as t on  t.lgnum = w.lgnum
                                     and t.spras = $session.system_language
    left outer join zexplbl_whpl as p on p.lgnum = w.lgnum
{
      @ObjectModel.text.element: ['WarehouseName']
  key w.lgnum as Warehouse,
      @Semantics.text: true
      t.lnumt as WarehouseName,
      p.werks as Plant
}
