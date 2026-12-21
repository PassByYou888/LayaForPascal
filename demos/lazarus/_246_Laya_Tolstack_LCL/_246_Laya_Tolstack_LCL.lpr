program _246_Laya_Tolstack_LCL;
// ============================================================================
//  Axial clearance chain: four tolerances stacked on one ruler, worst case vs
//  statistics, and 200000 Monte Carlo assemblies in a histogram. The question is
//  whether to tighten every tolerance or release on first-piece inspection plus
//  shim selection.
//
//  Command line: -selftest     log three shim settings, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _246_Laya_Tolstack_LCL_Frm;

begin
  Application.Title := 'Tolerance stack-up (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaTolstackForm, LayaTolstackForm);
  Application.Run;
end.