program _245_Laya_Illuminance;
// ============================================================================
//  _245_Laya_Illuminance - 照度 · 灯怎么摆
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Illuminance_Frm in 'Laya_Illuminance_Frm.pas' {TLayaIlluminanceForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaIlluminanceForm, LayaIlluminanceForm);
  Application.Run;
end.
