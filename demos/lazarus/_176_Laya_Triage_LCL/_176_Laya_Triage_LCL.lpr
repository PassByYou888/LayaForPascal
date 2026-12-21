program _176_Laya_Triage_LCL;
// ============================================================================
//  Lazarus / LCL front end for laya ticket triage.
//
//  The form and every widget come from _176_Laya_Triage_LCL_Frm.lfm - no
//  control is created in code. See the unit header for what the demo does and
//  which runtime files it owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _176_Laya_Triage_LCL_Frm;

begin
  Application.Title := '工单智能分诊 · laya 决策引擎';
  Application.Initialize;
  Application.CreateForm(TLayaTriageForm, LayaTriageForm);
  Application.Run;
end.
