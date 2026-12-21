program _203_Laya_ColdChainWall_LCL;
// ============================================================================
//  Cold-chain monitoring wall - Lazarus/LCL port of _203_Laya_ColdChainWall.
//  A 24 x 96 temperature wall, a per-probe curve, and a dispatch priority that
//  laya drafts while the peak / consecutive-hour rule keeps the last word.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _203_Laya_ColdChainWall_LCL_Frm;

begin
  Application.Title := '冷链温度巡监墙（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaColdForm, LayaColdForm);
  Application.Run;
end.