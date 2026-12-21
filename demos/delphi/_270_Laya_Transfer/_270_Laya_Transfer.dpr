program _270_Laya_Transfer;
// ============================================================================
//  _270_Laya_Transfer - 6 家门店互相调货，运费和账没人算得清
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Transfer_Frm in 'Laya_Transfer_Frm.pas' {TLayaTransferForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaTransferForm, LayaTransferForm);
  Application.Run;
end.
