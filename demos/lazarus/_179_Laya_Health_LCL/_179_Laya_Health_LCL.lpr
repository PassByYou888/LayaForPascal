program _179_Laya_Health_LCL;
// ============================================================================
//  Lazarus / LCL service console for a laya decision service.
//
//  Where 176/177/178 ask and answer, this window is the operational view: it
//  ATTACHES to a service the operator already started, shows what the service
//  reports about itself (health), what it can answer (catalog), and runs one
//  `router` request so the decision path is visible on a live request.
//
//  Every widget comes from _179_Laya_Health_LCL_Frm.lfm; no control is created
//  in code.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _179_Laya_Health_LCL_Frm;

begin
  Application.Title := 'laya 服务控制台 · Lazarus / LCL';
  Application.Initialize;
  Application.CreateForm(TLayaHealthForm, LayaHealthForm);
  Application.Run;
end.
