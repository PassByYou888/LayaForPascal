program _193_Laya_ReliabilityWeibull_LCL;
// ============================================================================
//  Warranty reliability - Lazarus/LCL port of _193_Laya_ReliabilityWeibull (VCL).
//  Right-censored Weibull MLE, a probability plot that shows whether one Weibull
//  is even the right model, B1/B10/B50/MTTF, and cumulative returns per 1000
//  units with and without the units laya reads as customer misuse.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _193_Laya_ReliabilityWeibull_LCL_Frm;

begin
  Application.Title := '可靠性分析 · 右删失 Weibull 与误用剔除';
  Application.Initialize;
  Application.CreateForm(TLayaReliabilityForm, LayaReliabilityForm);
  Application.Run;
end.
