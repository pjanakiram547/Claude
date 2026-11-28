@EndUserText.label: 'RA-094 Export label items (TU / Delivery / Product)'
@ObjectModel.query.implementedBy: 'ABAP:ZCL_EXPLBL_ITEM_QUERY'
define custom entity ZC_EXPLBL_Item
{
      @EndUserText.label: 'Delivery'
  key Delivery               : abap.char(35);
      @EndUserText.label: 'Delivery Item (parent, hierarchy level 0)'
  key DeliveryItem           : abap.char(10);
      @EndUserText.label: 'Transportation Unit'
      TransportationUnit     : abap.char(18);
      @EndUserText.label: 'Warehouse'
      @Consumption.valueHelpDefinition: [{ entity: { name: 'ZC_EXPLBL_Warehouse', element: 'Warehouse' } }]
      Warehouse              : abap.char(4);
      @EndUserText.label: 'Planned Goods Issue Date'
      GoodsIssueDate         : abap.dats;
      @EndUserText.label: 'Ship-To Party'
      ShipToParty            : abap.char(10);
      @EndUserText.label: 'Ship-To Name'
      ShipToName             : abap.char(80);
      @EndUserText.label: 'Ship-To Country'
      @Consumption.valueHelpDefinition: [{ entity: { name: 'ZC_EXPLBL_Country', element: 'Country' } }]
      ShipToCountry          : abap.char(3);
      @EndUserText.label: 'Certificate Number (Z006)'
      CertificateNumber      : abap.char(40);
      @EndUserText.label: 'Material'
      Material               : abap.char(40);
      @EndUserText.label: 'Description'
      MaterialDescription    : abap.char(40);
      @EndUserText.label: 'Oldest Production Date'
      EarliestProductionDate : abap.dats;
      @EndUserText.label: 'Newest Production Date'
      LatestProductionDate   : abap.dats;
      @EndUserText.label: 'Earliest Expiration Date'
      EarliestExpirationDate : abap.dats;
      @EndUserText.label: 'Latest Expiration Date'
      LatestExpirationDate   : abap.dats;
      @EndUserText.label: 'Batches (comma separated, sorted)'
      Batches                : abap.char(255);
      @EndUserText.label: 'Default Label QTY'
      LabelQuantity          : abap.int4;
}
