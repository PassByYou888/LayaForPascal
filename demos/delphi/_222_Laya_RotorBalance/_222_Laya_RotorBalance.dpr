program _222_Laya_RotorBalance;
// ============================================================================
//  _222_Laya_RotorBalance - 转子动平衡 · 在极坐标盘上手工配重
//
//  Drag a correction weight around a polar disc: the angle sets the phase,
//  the distance from centre sets the mass. The residual unbalance vector
//  shrinks live, and the eccentricity is graded against ISO 1940 (G2.5/G6.3/G16).
//
//  Command line: -selftest  auto balance, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_RotorBalance_Frm in 'Laya_RotorBalance_Frm.pas' {LayaRotorForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRotorForm, LayaRotorForm);
  Application.Run;
end.
