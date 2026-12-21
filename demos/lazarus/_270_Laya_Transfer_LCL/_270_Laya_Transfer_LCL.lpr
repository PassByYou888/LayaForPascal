program _270_Laya_Transfer_LCL;

{$mode objfpc}{$H+}

// A chord diagram of stock transfers between six stores and one central
// warehouse: ad hoc swapping draws a tangled web, hub dispatch draws an umbrella.

uses
  Interfaces, Forms,
  _270_Laya_Transfer_LCL_Frm;

begin
  Application.Title := 'Laya Transfer (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaTransferForm, LayaTransferForm);
  Application.Run;
end.
