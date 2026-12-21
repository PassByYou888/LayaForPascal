program _247_Laya_SpcDrift;
// ============================================================================
//  _247_Laya_SpcDrift - 控制图 · 漂移谁先抓到
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_SpcDrift_Frm in 'Laya_SpcDrift_Frm.pas' {TLayaSpcDriftForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSpcDriftForm, LayaSpcDriftForm);
  Application.Run;
end.
