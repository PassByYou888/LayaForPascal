program _287_Laya_QQPlot;
// ============================================================================
//  _287_Laya_QQPlot - 按正态定的 ±3σ 规格，误判了 2.3% 的好电池
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  QQPlot in 'QQPlot.pas' {TLayaQQPlotForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaQQPlotForm, LayaQQPlotForm);
  Application.Run;
end.
