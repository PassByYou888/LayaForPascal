program _221_Laya_PumpMix;
// ============================================================================
//  _221_Laya_PumpMix - 泵房 · 开哪几台泵最省电
//
//  Six parallel pumps, one pipe network. Click a pump card and the combined
//  H-Q curve redraws, the duty point slides along the system curve, and the
//  shaft power and system efficiency follow. Enumerating all 63 combinations
//  shows the cheapest set that still meets 260 m3/h at 38 m.
//
//  Command line: -selftest  auto-pick, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_PumpMix_Frm in 'Laya_PumpMix_Frm.pas' {LayaPumpForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaPumpForm, LayaPumpForm);
  Application.Run;
end.
