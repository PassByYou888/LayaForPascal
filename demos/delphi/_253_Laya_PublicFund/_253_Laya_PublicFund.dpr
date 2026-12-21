program _253_Laya_PublicFund;
// ============================================================================
//  _253_Laya_PublicFund - 小区公共收益·69 万广告费哪去了
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_PublicFund_Frm in 'Laya_PublicFund_Frm.pas' {TLayaPublicFundForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaPublicFundForm, LayaPublicFundForm);
  Application.Run;
end.
