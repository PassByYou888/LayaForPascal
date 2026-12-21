program _238_Laya_WaterHammer;
// ============================================================================
//  _238_Laya_WaterHammer - 关阀水锤压力波：缓闭多慢才不爆管
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_WaterHammer_Frm in 'Laya_WaterHammer_Frm.pas' {TLayaHammerForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaHammerForm, LayaHammerForm);
  Application.Run;
end.
