program _207_Laya_MarginBridge_LCL;
// ============================================================================
//  Gross margin bridge + attribution tree - Lazarus/LCL port of
//  _207_Laya_MarginBridge. The tree splits a three point margin drop into five
//  directions and then into line items; the bridge walks 22.4% to 19.2% bar by
//  bar. Click a node to isolate one branch; ask laya to name the culprit while
//  the local rule keeps the score.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _207_Laya_MarginBridge_LCL_Frm;

begin
  Application.Title := '毛利率桥（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaMarginForm, LayaMarginForm);
  Application.Run;
end.