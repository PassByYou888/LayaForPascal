program _244_Laya_ColorMatch_LCL;
// ============================================================================
//  Dyehouse recipe matching: three dyes, one triangle, two conflicting goals.
//  Delta-E says "how close", the fastness limit says "how much blue is legal",
//  and the price says "what the batch costs".
//
//  Command line: -selftest             log both optima, snapshot, exit
//                -selftest -attach      same, but ask a live laya service first
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _244_Laya_ColorMatch_LCL_Frm;

begin
  Application.Title := 'Recipe colour matching (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaColorForm, LayaColorForm);
  Application.Run;
end.
