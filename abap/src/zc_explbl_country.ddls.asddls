@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'RA-094 Ship-to country value help'
@ObjectModel.dataCategory: #VALUE_HELP
define view entity ZC_EXPLBL_Country
  as select from I_CountryText
{
      @ObjectModel.text.element: ['CountryName']
  key Country,
      @Semantics.text: true
      CountryName
}
where
  Language = $session.system_language
