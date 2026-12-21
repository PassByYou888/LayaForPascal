program _247_Laya_SpcDrift_LCL;
// ============================================================================
//  Same 120 parts, three control charts: a classical 3-sigma point chart, EWMA
//  (lambda 0.2) and a tabular CUSUM (k 0.5, h 4). Which one catches a mean shift
//  of delta sigma, and how many nuisance alarms does that speed cost?
//
//  Command line: -selftest     log three deltas, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _247_Laya_SpcDrift_LCL_Frm;

begin
  Application.Title := 'SPC drift detection (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaSpcDriftForm, LayaSpcDriftForm);
  Application.Run;
end.