@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'RA-094 Print type value help'
@ObjectModel.resultSet.sizeCategory: #XS
@ObjectModel.dataCategory: #VALUE_HELP
define view entity ZI_EXPLBL_PrintTypeVH
  as select from DDCDS_CUSTOMER_DOMAIN_VALUE_T( p_domain_name: 'ZEXPLBL_PTYPE' )
{
      @ObjectModel.text.element: ['Description']
  key cast( value_low as zexplbl_ptype ) as PrintType,
      @Semantics.text: true
      text                               as Description
}
where
  language = $session.system_language
