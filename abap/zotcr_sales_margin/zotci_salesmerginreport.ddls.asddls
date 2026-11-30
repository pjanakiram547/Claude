@AbapCatalog.viewEnhancementCategory: [ #NONE ]
@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'Sales Margin Report basic'
@Metadata.ignorePropagatedAnnotations: true
/*---------------------------------------------------------------------
  RA_045 Darden test fixes
  - Partner associations: the old _SoPartner_SH had
      PartnerFunction = 'WE' AND = 'SP' AND = 'ZC' AND = 'ZR'
    which can never be true -> Ship-to / Carrier columns always empty.
    Now one [0..1] association per partner function (internal codes).
  - #3 Customer Hierarchy (VBPA 1A-1D, header level) added.
  - #1 Document Date (VBAK-AUDAT = SalesDocumentDate) and Customer
    Reference (BSTNK) added - only CreationDate (ERDAT) existed before,
    so the "Document Date" filter could not work.
  - OpenQuantityIndicator was mapped to OrderQuantityUnit -> removed
    (compute it in ABAP from delivered qty, or re-add with _Delivery).
  - Weights now reference ItemWeightUnit (not OrderQuantityUnit).
  - Typos: label "Mergin", alias "CustomeRPartherFunction".
  NOTE: the view name ZOTCI_SalesMerginReport is kept on purpose -
  renaming it would break every consumer.
---------------------------------------------------------------------*/
define view entity ZOTCI_SalesMerginReport
  as select from I_SalesDocument          as _salesDocument
    inner join   I_SalesDocumentItemBasic as _item on _salesDocument.SalesDocument = _item.SalesDocument

  association [0..1] to E_SalesDocumentItemBasic    as _Eitem            on  $projection.SalesDocument     = _Eitem.SalesDocument
                                                                         and $projection.SalesDocumentItem = _Eitem.SalesDocumentItem
  association [0..1] to I_MaterialText              as _OrigMaterialText on  $projection.Material       = _OrigMaterialText.Material
                                                                         and _OrigMaterialText.Language = $session.system_language

  // Header partners - one association per function, internal codes (VBPA-PARVW)
  association [0..1] to I_SalesDocumentPartner      as _PartnerWE        on  $projection.SalesDocument = _PartnerWE.SalesDocument
                                                                         and _PartnerWE.PartnerFunction = 'WE'   // Ship-to
  association [0..1] to I_SalesDocumentPartner      as _PartnerSP        on  $projection.SalesDocument = _PartnerSP.SalesDocument
                                                                         and _PartnerSP.PartnerFunction = 'SP'   // Forwarding agent
  association [0..1] to I_SalesDocumentPartner      as _PartnerZC        on  $projection.SalesDocument = _PartnerZC.SalesDocument
                                                                         and _PartnerZC.PartnerFunction = 'ZC'
  association [0..1] to I_SalesDocumentPartner      as _PartnerZR        on  $projection.SalesDocument = _PartnerZR.SalesDocument
                                                                         and _PartnerZR.PartnerFunction = 'ZR'

  // #3 Customer hierarchy partners
  association [0..1] to I_SalesDocumentPartner      as _Hier1A           on  $projection.SalesDocument = _Hier1A.SalesDocument
                                                                         and _Hier1A.PartnerFunction = '1A'
  association [0..1] to I_SalesDocumentPartner      as _Hier1B           on  $projection.SalesDocument = _Hier1B.SalesDocument
                                                                         and _Hier1B.PartnerFunction = '1B'
  association [0..1] to I_SalesDocumentPartner      as _Hier1C           on  $projection.SalesDocument = _Hier1C.SalesDocument
                                                                         and _Hier1C.PartnerFunction = '1C'
  association [0..1] to I_SalesDocumentPartner      as _Hier1D           on  $projection.SalesDocument = _Hier1D.SalesDocument
                                                                         and _Hier1D.PartnerFunction = '1D'

  association [0..1] to I_SalesDocumentScheduleLine as _ScheduleLine     on  $projection.SalesDocument               = _ScheduleLine.SalesDocument
                                                                         and $projection.SalesDocumentItem           = _ScheduleLine.SalesDocumentItem
                                                                         and _ScheduleLine.IsRequestedDelivSchedLine = 'X'
{
  key _salesDocument.SalesDocument                 as SalesDocument,
  key _item.SalesDocumentItem                      as SalesDocumentItem,

      _salesDocument.SalesDocumentType,
      _salesDocument.SalesOrganization,
      _salesDocument.DistributionChannel,
      _salesDocument.OrganizationDivision,
      _salesDocument.SalesGroup,
      _salesDocument.SalesOffice,
      _salesDocument.SalesDistrict,
      _salesDocument.SalesDocumentDate             as SODocumentDate,     // #1 VBAK-AUDAT
      _salesDocument.PurchaseOrderByCustomer       as CustomerReference,  // VBAK-BSTNK
      _salesDocument.CreatedByUser                 as SOCreatedBy,
      _salesDocument.CreationDate                  as SOCreatedon,        // VBAK-ERDAT
      _salesDocument.SDDocumentReason,
      _salesDocument.DeliveryBlockReason,
      _salesDocument.HeaderBillingBlockReason,
      _salesDocument.SoldToParty,
      _salesDocument.ShippingCondition,
      _salesDocument.OverallSDProcessStatus,
      _salesDocument.OverallDeliveryStatus,
      _salesDocument.HeaderBillgIncompletionStatus,
      _salesDocument.CustomerPaymentTerms          as paymentTerms,
      _salesDocument.IncotermsClassification       as incoterms,
      _salesDocument._SoldToParty.CustomerFullName as SoldToPartyName,

      // Ship-to
      _PartnerWE.Customer                          as shipToParty,
      _PartnerWE._Address.Country                  as ShipToCountry,

      // #3 Customer hierarchy: first maintained of 1A (top node) .. 1D - confirm priority with functional team
      coalesce( _Hier1A.Customer, coalesce( _Hier1B.Customer,
        coalesce( _Hier1C.Customer, _Hier1D.Customer ) ) )                     as CustHierarchyCustomer,
      coalesce( _Hier1A._Address.FullName, coalesce( _Hier1B._Address.FullName,
        coalesce( _Hier1C._Address.FullName, _Hier1D._Address.FullName ) ) )   as CustHierarchyCustomerName,

      _item.Material                               as Material,
      _OrigMaterialText.MaterialName               as MaterialDescription,
      _item.SalesDocumentItemCategory,
      _item.SalesDocumentRjcnReason,
      _item.ProductHierarchyNode,
      _item.Division,

      @Semantics.quantity.unitOfMeasure: 'OrderQuantityUnit'
      _item.OrderQuantity,
      _item.OrderQuantityUnit,

      @Semantics.quantity.unitOfMeasure: 'ItemWeightUnit'
      _item.ItemGrossWeight,
      @Semantics.quantity.unitOfMeasure: 'ItemWeightUnit'
      _item.ItemNetWeight,
      _item.ItemWeightUnit,

      _item.Plant,
      _item.StorageLocation,
      _item.AdditionalMaterialGroup4,
      _item.AdditionalMaterialGroup5,

      // #6 currency - the ABAP output field must be filled from THIS field
      @Semantics.amount.currencyCode: 'TransactionCurrency'
      _item.NetPriceAmount                         as unitPrice,
      @Semantics.amount.currencyCode: 'TransactionCurrency'
      _item.NetAmount                              as TotalPrice,
      _item.TransactionCurrency,

      _item.CommittedDeliveryDate                  as ConfirmedDeliveryDate,
      _Eitem.ProductHierarchy1,
      _Eitem.ProductHierarchy2,
      _Eitem.ProductHierarchy3,
      _Eitem.ProductHierarchy4,
      _Eitem.ProductHierarchy5,
      _Eitem.ProductHierarchy6,
      _Eitem.ProductHierarchy7,
      _Eitem.Zsdi_productCategory1,
      _Eitem.Zsdi_prodDateFrom,
      _Eitem.Zsdi_prodDateTo,

      _ScheduleLine.GoodsIssueDate,

      // Carriers
      _PartnerSP.Supplier                          as Carrier_SP,
      _PartnerSP._Address.FullName                 as Carrier_SP_Name,
      _PartnerZC.Supplier                          as Carrier_ZC,
      _PartnerZC._Address.FullName                 as Carrier_ZC_Name,
      _PartnerZR.Supplier                          as Carrier_ZR,
      _PartnerZR._Address.FullName                 as Carrier_ZR_Name
}
