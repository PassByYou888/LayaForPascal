program _196_Laya_DoseResponse_LCL;
// ============================================================================
//  Dose response - Lazarus/LCL port of _196_Laya_DoseResponse (VCL).
//  A damped Gauss-Newton 4PL fit on the log axis with standard errors and 95%
//  intervals, residuals, and a refit that drops the points the bench note marks
//  as irregular - the keyword rule decides, laya's verdict is the second opinion.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _196_Laya_DoseResponse_LCL_Frm;

begin
  Application.Title := '剂量响应 · 4PL 拟合与备注剔除';
  Application.Initialize;
  Application.CreateForm(TLayaDoseForm, LayaDoseForm);
  Application.Run;
end.
