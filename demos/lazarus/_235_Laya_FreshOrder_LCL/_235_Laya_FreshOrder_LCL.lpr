program _235_Laya_FreshOrder_LCL;
// ============================================================================
//  Daily order size for leafy greens: two-period newsvendor with carry-over.
//  Single-period fractile versus a Monte Carlo sweep with common random numbers.
//
//  Command line: -selftest   compare both answers, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _235_Laya_FreshOrder_LCL_Frm;

begin
  Application.Title := 'Fresh order sizing (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaFreshForm, LayaFreshForm);
  Application.Run;
end.