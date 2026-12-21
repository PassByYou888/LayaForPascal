program _210_Laya_FlowBottleneck_LCL;
// ============================================================================
//  Shop floor flow - Lazarus/LCL port of _210_Laya_FlowBottleneck. Flow width
//  and PageRank bubble size on one graph, WIP and waiting hours underneath.
//  Click a station and the upstream chain turns red, the downstream blue.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _210_Laya_FlowBottleneck_LCL_Frm;

begin
  Application.Title := '工序流转卡点（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaFlowForm, LayaFlowForm);
  Application.Run;
end.