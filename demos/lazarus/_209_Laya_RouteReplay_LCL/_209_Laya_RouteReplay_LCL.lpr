program _209_Laya_RouteReplay_LCL;
// ============================================================================
//  Last-mile route replay - Lazarus/LCL port of _209_Laya_RouteReplay. Every
//  2-opt improvement is a frame you can scrub; the printed sheet order is frame
//  zero, the final tour is what the rider gets.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _209_Laya_RouteReplay_LCL_Frm;

begin
  Application.Title := '末端配送路线回放（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaRouteForm, LayaRouteForm);
  Application.Run;
end.