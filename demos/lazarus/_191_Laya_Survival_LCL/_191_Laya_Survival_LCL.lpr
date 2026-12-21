program _191_Laya_Survival_LCL;
// ============================================================================
//  Oncology survival readout - Lazarus/LCL port of _191_Laya_Survival (VCL).
//  Kaplan-Meier per arm, Greenwood median CI, unstratified log-rank and hazard
//  ratio, then the same log-rank inside ECOG strata (human coding, and again
//  with laya's reading of the nurse note as a sensitivity analysis).
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _191_Laya_Survival_LCL_Frm;

begin
  Application.Title := '生存分析 · Kaplan-Meier 与分层 log-rank';
  Application.Initialize;
  Application.CreateForm(TLayaSurvForm, LayaSurvForm);
  Application.Run;
end.
