program _243_Laya_OrderMatch;
// ============================================================================
//  _243_Laya_OrderMatch - 撮合 · 限价盘怎么配
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_OrderMatch_Frm in 'Laya_OrderMatch_Frm.pas' {TLayaMatchForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaMatchForm, LayaMatchForm);
  Application.Run;
end.
