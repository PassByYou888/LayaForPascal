program _294_Laya_FanChart;
// ============================================================================
//  _294_Laya_FanChart - 按最可能值报工期，八成要延期
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  FanChart in 'FanChart.pas' {TLayaFanChartForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaFanChartForm, LayaFanChartForm);
  Application.Run;
end.
