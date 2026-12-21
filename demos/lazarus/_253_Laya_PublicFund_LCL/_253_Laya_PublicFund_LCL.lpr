program _253_Laya_PublicFund_LCL;

{$mode objfpc}{$H+}

// Common-area income as a Sankey: five sources, one pool, six destinations, and
// the audit threshold applied to the gap between the books and the contract.

uses
  Interfaces, Forms,
  _253_Laya_PublicFund_LCL_Frm;

begin
  Application.Title := 'Laya PublicFund (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaPublicFundForm, LayaPublicFundForm);
  Application.Run;
end.
