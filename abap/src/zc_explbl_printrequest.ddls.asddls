@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'RA-094 Label print request (log) - projection'
@Metadata.allowExtensions: true
define root view entity ZC_EXPLBL_PrintRequest
  provider contract transactional_query
  as projection on ZR_EXPLBL_PrintRequest
{
  key RequestId,
      ParentRequestId,
      LabelType,
      Plant,
      Warehouse,
      PrinterName,
      TransportationUnit,
      Delivery,
      DeliveryItem,
      Material,
      LabelQuantity,
      DefaultQuantity,
      ItemSequence,
      Status,
      CorrelationId,
      Message,
      Payload,
      CreatedBy,
      CreatedAt,
      LastChangedAt,
      LocalLastChanged
}
