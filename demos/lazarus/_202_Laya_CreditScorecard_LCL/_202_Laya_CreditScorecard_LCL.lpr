program _202_Laya_CreditScorecard_LCL;
// ============================================================================
//  Credit scorecard desk - Lazarus/LCL port of _202_Laya_CreditScorecard.
//  One cut-off slider, three live pictures and four reported numbers; laya
//  drafts a policy, the profit-slope rule decides.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _202_Laya_CreditScorecard_LCL_Frm;

begin
  Application.Title := '信贷审批台（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaCreditForm, LayaCreditForm);
  Application.Run;
end.