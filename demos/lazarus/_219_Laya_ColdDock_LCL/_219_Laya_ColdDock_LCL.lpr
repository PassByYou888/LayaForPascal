program _219_Laya_ColdDock_LCL;
// ============================================================================
//  Cold-store docks - Lazarus/LCL port of _219_Laya_ColdDock. A Gantt board of
//  four docks (frozen / chilled / ambient / swing) and eight trucks; bars can be
//  dragged between docks and times, and every drop is validated on the spot.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _219_Laya_ColdDock_LCL_Frm;

begin
  Application.Title := 'Cold-store docks - planning eight trucks (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaColdDockForm, LayaColdDockForm);
  Application.Run;
end.
