program _186_Laya_Threshold_LCL;
// ============================================================================
//  LayA threshold sweep - Lazarus/LCL port of the VCL demo _186.
//  The probability laya returns for one noul question is the only input; every
//  other number in the window is a re-cut of that same vector.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _186_Laya_Threshold_LCL_Frm;

begin
  Application.Title := '阈值扫描 · 风险分数该切在哪里';
  Application.Initialize;
  Application.CreateForm(TLayaThresholdForm, LayaThresholdForm);
  Application.Run;
end.
