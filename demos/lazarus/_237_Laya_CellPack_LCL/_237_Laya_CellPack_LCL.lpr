program _237_Laya_CellPack_LCL;
// ============================================================================
//  Cell binning and pack assembly: in-pack capacity spread against pack yield.
//  Greedy bin packing over 240 cells, swept across 22 spread limits, drawn as a
//  staircase with the knee marked.
//
//  Command line: -selftest   log the loosest and default scenes, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _237_Laya_CellPack_LCL_Frm;

begin
  Application.Title := 'Cell binning and pack assembly (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaCellForm, LayaCellForm);
  Application.Run;
end.
