program _199_Laya_StreamSpc_LCL;
// ============================================================================
//  Streaming SPC board - Lazarus/LCL port of _199_Laya_StreamSpc.
//  Wafer stream, X chart, EWMA and two-sided CUSUM on one screen; the
//  maintenance log is read by laya so a "known intervention" can be separated
//  from a genuine process drift.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _199_Laya_StreamSpc_LCL_Frm;

begin
  Application.Title := '在线流控看板（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaStreamForm, LayaStreamForm);
  Application.Run;
end.
