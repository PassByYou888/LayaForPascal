program _226_Laya_WebTension_LCL;
// ============================================================================
//  Web tension and register control - Lazarus/LCL port. The tension loop and
//  the register error are simulated together; the PI gains are dragged on a
//  two-dimensional pad and the overshoot / settling / register peak update live.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _226_Laya_WebTension_LCL_Frm;

begin
  Application.Title := 'Web tension and register control (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaWebForm, LayaWebForm);
  Application.Run;
end.
