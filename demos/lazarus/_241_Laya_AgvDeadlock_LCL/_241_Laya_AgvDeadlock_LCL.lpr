program _241_Laya_AgvDeadlock_LCL;
// ============================================================================
//  Grid-warehouse AGV deadlock: the same map and task stream are simulated for
//  600 steps under three avoidance rules (free racing, priority backoff,
//  reserve-next-cell) so throughput and deadlock counts can be compared before
//  a site commits to a policy.
//
//  Command line: -selftest             log all three rule totals, snapshot, exit
//                -selftest -attach      same, but ask a live laya service first
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _241_Laya_AgvDeadlock_LCL_Frm;

begin
  Application.Title := 'AGV deadlock rules (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaAgvForm, LayaAgvForm);
  Application.Run;
end.
