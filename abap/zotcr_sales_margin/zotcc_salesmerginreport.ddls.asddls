@AbapCatalog.viewEnhancementCategory: [ #NONE ]
@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'Sales Margin Report'
@Metadata.ignorePropagatedAnnotations: true
/*---------------------------------------------------------------------
  RA_045 Darden test fixes (consumption view)
  - #9 duplicates: _Delivery is [0..*]; every _Delivery field in the
    projection joins ALL delivery rows of the SO item, incl. batch-split
    sub-items (900001+). Path filter keeps main delivery items only.
    Remaining doubling (batch / blank batch rows) comes from inside
    ZOTCI_DeliveryMarginReport - see TEST_FINDINGS_FIXES.md #9.
  - _billing was [1..1]: wrong for unbilled items and for items with
    several billing docs (invoice + cancellation) -> [0..1] + filter.
  - Follows the corrected basic view: Document Date, Customer Reference,
    Customer Hierarchy, carriers SP/ZC/ZR; removed PartnerFunction,
    CustomeRPartherFunction, Carrier_SH(_Name), OpenQuantityIndicator
    (they were always empty / wrong).
  - SO item weights now reference SOItemWeightUnit (name clash with the
    delivery ItemWeightUnit).
---------------------------------------------------------------------*/
define view entity ZOTCC_SALESMERGINREPORT
  as select from ZOTCI_SalesMerginReport as _salesmargin

  association [0..*] to ZOTCI_DeliveryMarginReport as _Delivery on  $projection.SalesDocument     = _Delivery.SalesDocument
                                                                and $projection.SalesDocumentItem = _Delivery.SalesDocumentItem

  association [0..1] to ZOTCI_BILLINGMARGINREPORT  as _billing  on  $projection.SalesDocument     = _billing.SalesDocument
                                                                and $projection.SalesDocumentItem = _billing.SalesDocumentItem
{
  key _salesmargin.SalesDocument,
  key _salesmargin.SalesDocumentItem,

      _salesmargin.SalesOrganization,
      _salesmargin.SalesDocumentType,
      _salesmargin.DistributionChannel,
      _salesmargin.OrganizationDivision,
      _salesmargin.SalesGroup,
      _salesmargin.SalesOffice,
      _salesmargin.SalesDistrict,
      _salesmargin.SODocumentDate,               // #1 Document Date (AUDAT)
      _salesmargin.CustomerReference,            // BSTNK
      _salesmargin.SOCreatedBy,
      _salesmargin.SOCreatedon,
      _salesmargin.SDDocumentReason,
      _salesmargin.DeliveryBlockReason,
      _salesmargin.HeaderBillingBlockReason,
      _salesmargin.SoldToParty,
      _salesmargin.SoldToPartyName,
      _salesmargin.ShippingCondition,
      _salesmargin.paymentTerms,
      _salesmargin.incoterms,
      _salesmargin.shipToParty,                  // ship-to (WE)
      _salesmargin.ShipToCountry,
      _salesmargin.CustHierarchyCustomer,        // #3
      _salesmargin.CustHierarchyCustomerName,    // #3
      _salesmargin.Material,
      _salesmargin.MaterialDescription,
      _salesmargin.MaterialDescription as ProductDescription,
      _salesmargin.SalesDocumentItemCategory,
      _salesmargin.SalesDocumentRjcnReason,
      _salesmargin.ProductHierarchyNode,
      _salesmargin.Division,

      @Semantics.quantity.unitOfMeasure: 'OrderQuantityUnit'
      _salesmargin.OrderQuantity,
      _salesmargin.OrderQuantityUnit,

      @Semantics.quantity.unitOfMeasure: 'SOItemWeightUnit'
      _salesmargin.ItemGrossWeight,
      @Semantics.quantity.unitOfMeasure: 'SOItemWeightUnit'
      _salesmargin.ItemNetWeight,
      _salesmargin.ItemWeightUnit      as SOItemWeightUnit,

      _salesmargin.OverallSDProcessStatus,
      _salesmargin.OverallDeliveryStatus,
      _salesmargin.HeaderBillgIncompletionStatus,
      _salesmargin.Plant,
      _salesmargin.StorageLocation,
      _salesmargin.AdditionalMaterialGroup4,
      _salesmargin.AdditionalMaterialGroup5,

      @Semantics.amount.currencyCode: 'TransactionCurrency'
      _salesmargin.unitPrice,
      @Semantics.amount.currencyCode: 'TransactionCurrency'
      _salesmargin.TotalPrice,
      _salesmargin.TransactionCurrency,          // #6 - map this to the ALV currency column

      _salesmargin.ConfirmedDeliveryDate,
      _salesmargin.ProductHierarchy1,
      _salesmargin.ProductHierarchy2,
      _salesmargin.ProductHierarchy3,
      _salesmargin.ProductHierarchy4,
      _salesmargin.ProductHierarchy5,
      _salesmargin.ProductHierarchy6,
      _salesmargin.ProductHierarchy7,
      _salesmargin.Zsdi_productCategory1,
      _salesmargin.Zsdi_prodDateFrom,
      _salesmargin.Zsdi_prodDateTo,
      _salesmargin.GoodsIssueDate,

      _salesmargin.Carrier_SP,
      _salesmargin.Carrier_SP_Name,
      _salesmargin.Carrier_ZC,
      _salesmargin.Carrier_ZC_Name,
      _salesmargin.Carrier_ZR,
      _salesmargin.Carrier_ZR_Name,

      // ---- Delivery: main items only (no batch-split sub-items) - #9
      //      Requires HigherLvlItmOfBatSpltItm (LIPS-UECHA) in ZOTCI_DeliveryMarginReport.
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].CustomerFullName,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DeliveryDocument,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DeliveryDocumentItem,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DeliveryDocumentItemNumc,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].PGIStatus,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DeliveryDocumentType,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ShippingPoint,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].CreatedByUser,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].CreationDate,

      @Semantics.quantity.unitOfMeasure: 'HeaderWeightUnit'
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].HeaderGrossWeight,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].HeaderWeightUnit,

      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ActualGoodsMovementDate,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DeliveryDate,        // #5 filter on this
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].OverallGoodsMovementStatus,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].GoodsMovementStatus,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].Material              as DeliveryMaterial,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DeliveryDocumentItemText,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ProposedDeliveryRoute,

      @Semantics.quantity.unitOfMeasure: 'DeliveryQuantityUnit'
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ActualDeliveryQuantity,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DeliveryQuantityUnit,

      @Semantics.quantity.unitOfMeasure: 'DelivQtyPUoMUnit'
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DelivQtyPUoM,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DelivQtyPUoMUnit,

      @Semantics.quantity.unitOfMeasure: 'ItemWeightUnit'
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ItemNetWeight         as DeliveryItemNetWeight,
      @Semantics.quantity.unitOfMeasure: 'ItemWeightUnit'
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ItemGrossWeight       as DeliveryItemGrossWeight,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ItemWeightUnit,

      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].Batch,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].ManufactureDate,
      _Delivery[ HigherLvlItmOfBatSpltItm = '000000' ].DocumentNumber,

      // ---- Billing
      _billing.BillingDocument,
      _billing.BillingDocumentItem,
      _billing.BillingDocumentType,
      _billing.PAYER,
      _billing.BillingDocumentDate,
      _billing.CreatedByUser    as BillingCreatedByUser,
      _billing.CreationDate     as billingCreationDate,
      _billing.DOCUMENTCURRENCY,
      _billing.DOCUMENTCURRENCY as billingcurrency,

      @Semantics.quantity.unitOfMeasure: 'BillingQuantityUnit'
      _billing.BillingQuantity,
      _billing.BillingQuantityUnit,

      @Semantics.amount.currencyCode: 'DocumentCurrency'
      _billing.NetAmount,

      // === Pivoted Conditions ===
      @Semantics.amount.currencyCode: 'ConditionCurrency_ZEA3'
      _billing.MarketingBillbacks_ZEA3,
      _billing.ConditionCurrency_ZEA3,

      @Semantics.amount.currencyCode: 'ConditionCurrency_YEA1'
      _billing.AccrualsRebates_YEA1,
      _billing.ConditionCurrency_YEA1,

      @Semantics.amount.currencyCode: 'ConditionCurrency_YCA2'
      _billing.PromoAllow_YCA2,
      _billing.ConditionCurrency_YCA2,

      @Semantics.amount.currencyCode: 'ConditionCurrency_YCA1'
      _billing.Brokerage_YCA1,
      _billing.ConditionCurrency_YCA1,
      _billing.FIStatus
}
