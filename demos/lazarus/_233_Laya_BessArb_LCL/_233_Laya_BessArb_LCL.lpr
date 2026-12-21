program _233_Laya_BessArb_LCL;
// ============================================================================
//  Factory battery storage: 24-hour peak/valley arbitrage plan - LCL.
//  A dynamic program over SOC states and power steps, wrapped in a sweep over
//  the demand cap, produces the hourly charge/discharge schedule.
//
//  Command line: -selftest   solve the default window, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _233_Laya_BessArb_LCL_Frm;

begin
  Application.Title := 'Battery storage arbitrage (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaBessForm, LayaBessForm);
  Application.Run;
end.