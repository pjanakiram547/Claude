@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'RA-094 Label print request (log) - root'
define root view entity ZR_EXPLBL_PrintRequest
  as select from zexplbl_log
{
  key request_id         as RequestId,
      parent_request_id  as ParentRequestId,
      label_type         as LabelType,
      plant              as Plant,
      warehouse          as Warehouse,
      printer_name       as PrinterName,
      transport_unit     as TransportationUnit,
      delivery           as Delivery,
      delivery_item      as DeliveryItem,
      product            as Material,
      label_qty          as LabelQuantity,
      default_qty        as DefaultQuantity,
      item_sequence      as ItemSequence,
      status             as Status,
      correlation_id     as CorrelationId,
      message            as Message,
      payload            as Payload,
      @Semantics.user.createdBy: true
      created_by         as CreatedBy,
      @Semantics.systemDateTime.createdAt: true
      created_at         as CreatedAt,
      @Semantics.systemDateTime.lastChangedAt: true
      last_changed_at    as LastChangedAt,
      @Semantics.systemDateTime.localInstanceLastChangedAt: true
      local_last_changed as LocalLastChanged
}
