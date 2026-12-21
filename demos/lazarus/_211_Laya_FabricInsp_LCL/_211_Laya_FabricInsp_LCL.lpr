program _211_Laya_FabricInsp_LCL;
// ============================================================================
//  Fabric inspection - Lazarus/LCL port of _211_Laya_FabricInsp. The machine
//  pre-marked nine places on a ten metre sample; only four of them are worth
//  points. Drag the brush over a mark to erase it, and the four point score,
//  the grade and the missed-defect warning follow at once.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _211_Laya_FabricInsp_LCL_Frm;

begin
  Application.Title := '验布机 · 哪一处该记分（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaFabricForm, LayaFabricForm);
  Application.Run;
end.