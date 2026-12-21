program _238_Laya_WaterHammer_LCL;
// ============================================================================
//  Valve closure surge on a transmission main: method of characteristics over
//  25 nodes, swept across 14 closure times, with the required closure time
//  interpolated where the peak head drops below design pressure.
//
//  Command line: -selftest   log fast / slow / default closures, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _238_Laya_WaterHammer_LCL_Frm;

begin
  Application.Title := 'Valve closure surge (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaHammerForm, LayaHammerForm);
  Application.Run;
end.
