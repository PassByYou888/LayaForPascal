program _271_Laya_Radar;
// ============================================================================
//  _271_Laya_Radar - 6 家维保商评标，平均分最高的那家最坑
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Radar in 'Radar.pas' {TLayaRadarForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRadarForm, LayaRadarForm);
  Application.Run;
end.
