program _236_Laya_WindBid;
// ============================================================================
//  _236_Laya_WindBid - 风电功率申报：分位数申报 vs 偏差考核
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_WindBid_Frm in 'Laya_WindBid_Frm.pas' {TLayaWindForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaWindForm, LayaWindForm);
  Application.Run;
end.
