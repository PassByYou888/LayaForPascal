program _287_Laya_QQPlot_LCL;

{$mode objfpc}{$H+}

// Pass or fail straight off the new gauge kills thin product: the gauge reads
// 0.7 um low at the bottom of its range. A consistency Q-Q chart makes the bend
// visible and shows why one offset cannot fix a bias curve.

uses
  Interfaces, Forms,
  _287_Laya_QQPlot_LCL_Frm;

begin
  Application.Title := 'Laya QQPlot (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaQQPlotForm, LayaQQPlotForm);
  Application.Run;
end.
