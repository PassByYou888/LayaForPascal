program _227_Laya_PipeRoute_LCL;
// ============================================================================
//  Mechanical pipe routing in a plant room, dragged live - Lazarus/LCL port.
//  Octile grid Dijkstra whose state carries the entry direction, so elbows can
//  be priced against metres of pipe.
//
//  Command line: -selftest   solve the default scene, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _227_Laya_PipeRoute_LCL_Frm;

begin
  Application.Title := 'Plant room pipe routing (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaPipeForm, LayaPipeForm);
  Application.Run;
end.
