program _195_Laya_ErlangC_LCL;
// ============================================================================
//  Staffing for an M/M/c queue - Lazarus/LCL port of _195_Laya_ErlangC (VCL).
//  Erlang C is closed form, so this demo carries no language model at all: the
//  window scans agent counts, finds the first one that clears the service
//  target and shows the wait curve and the service-level bars.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _195_Laya_ErlangC_LCL_Frm;

begin
  Application.Title := '坐席容量 · Erlang C 排队决策';
  Application.Initialize;
  Application.CreateForm(TLayaErlangForm, LayaErlangForm);
  Application.Run;
end.
