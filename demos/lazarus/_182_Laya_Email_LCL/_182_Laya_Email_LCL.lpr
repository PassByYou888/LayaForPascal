program _182_Laya_Email_LCL;
// ============================================================================
//  Lazarus / LCL front end for inbound email triage.
//
//  The form and every widget come from _182_Laya_Email_LCL_Frm.lfm - no control
//  is created in code. See the unit header for what the demo does and which
//  runtime files it owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _182_Laya_Email_LCL_Frm;

begin
  Application.Title := '邮件智能分诊 · laya 决策引擎';
  Application.Initialize;
  Application.CreateForm(TLayaEmailForm, LayaEmailForm);
  Application.Run;
end.
