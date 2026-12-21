program _178_Laya_Batch_LCL;
// ============================================================================
//  Lazarus / LCL front end for laya batch ticket triage.
//
//  A queue of tickets goes out in ONE round trip (Router.predict_batch), so ten
//  tickets share forward passes instead of paying ten latencies. The grid, the
//  buttons and the status bar all come from _178_Laya_Batch_LCL_Frm.lfm; no
//  control is created in code.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _178_Laya_Batch_LCL_Frm;

begin
  Application.Title := '工单队列 · laya 批量分诊';
  Application.Initialize;
  Application.CreateForm(TLayaBatchForm, LayaBatchForm);
  Application.Run;
end.
