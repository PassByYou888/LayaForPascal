program _192_Laya_CreditPD_LCL;
// ============================================================================
//  Retail scorecard monitoring - Lazarus/LCL port of _192_Laya_CreditPD (VCL).
//  AUC / Gini / KS, a Hosmer-Lemeshow calibration test, PSI between the first
//  and second half of the book, a PD decile table and a profit scan over
//  cut-offs; laya reads the account manager's remark for genuine hardship and
//  that reading drives a reported (never applied) PD overlay.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _192_Laya_CreditPD_LCL_Frm;

begin
  Application.Title := '评分卡监控 · AUC/KS/PSI 与困难 overlay';
  Application.Initialize;
  Application.CreateForm(TLayaCreditForm, LayaCreditForm);
  Application.Run;
end.
