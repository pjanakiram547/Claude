@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'RA-094 Printers per plant and print type'
define view entity ZC_EXPLBL_Printer
  as select from zexplbl_prn
  association [0..1] to ZI_EXPLBL_PrintTypeVH as _PrintType on $projection.PrintType = _PrintType.PrintType
{
  key zlgnum     as Warehouse,
      @Consumption.valueHelpDefinition: [{ entity: { name: 'ZI_EXPLBL_PrintTypeVH', element: 'PrintType' } }]
  key zptype     as PrintType,
  key zprntn     as PrinterName,
      is_default as IsDefault,
      _PrintType
}
