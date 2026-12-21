program _233_Laya_BessArb;
// ============================================================================
//  _233_Laya_BessArb - 工厂储能峰谷套利：24 时段电价 × 充放电计划 × 需量削峰
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_BessArb_Frm in 'Laya_BessArb_Frm.pas' {LayaBessForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBessForm, LayaBessForm);
  Application.Run;
end.
