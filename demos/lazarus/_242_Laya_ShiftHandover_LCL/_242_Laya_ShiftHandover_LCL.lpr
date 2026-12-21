program _242_Laya_ShiftHandover_LCL;
// ============================================================================
//  Shift handover as a knapsack with travel time: 12 open items, three picking
//  methods, and a budget sweep from 30 to 300 minutes comparing the exact DP
//  bound against ratio-first and oldest-first greedy picks.
//
//  Command line: -selftest             log the three methods, snapshot, exit
//                -selftest -attach      same, but ask a live laya service first
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _242_Laya_ShiftHandover_LCL_Frm;

begin
  Application.Title := 'Shift handover knapsack (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaShiftForm, LayaShiftForm);
  Application.Run;
end.