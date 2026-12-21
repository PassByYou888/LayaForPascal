program _197_Laya_MonteCarloPert_LCL;
// ============================================================================
//  Monte Carlo schedule risk - Lazarus/LCL port of _197_Laya_MonteCarloPert.
//  A PERT network is sampled 20,000 times with triangular draws; the CDF answers
//  "what date can I promise" and the criticality bars answer "which activity
//  quietly decides the date". laya only classifies the planner notes.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _197_Laya_MonteCarloPert_LCL_Frm;

begin
  Application.Title := '项目排期 · 蒙特卡洛 PERT（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaPertForm, LayaPertForm);
  Application.Run;
end.
