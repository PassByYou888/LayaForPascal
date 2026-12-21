program _198_Laya_ClaimTriage_LCL;
// ============================================================================
//  Claim triage desk - Lazarus/LCL port of _198_Laya_ClaimTriage.
//  Thirty claims, judged one at a time, with the three books kept live; laya
//  counts missing documents and flags repeat reports as a second opinion only.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _198_Laya_ClaimTriage_LCL_Frm;

begin
  Application.Title := '理赔单证分诊台（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaTriageForm, LayaTriageForm);
  Application.Run;
end.
