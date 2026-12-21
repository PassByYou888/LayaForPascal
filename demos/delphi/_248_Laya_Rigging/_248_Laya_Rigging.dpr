program _248_Laya_Rigging;
// ============================================================================
//  _248_Laya_Rigging - 吊装 · 两根索谁先断
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Rigging_Frm in 'Laya_Rigging_Frm.pas' {TLayaRiggingForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRiggingForm, LayaRiggingForm);
  Application.Run;
end.
