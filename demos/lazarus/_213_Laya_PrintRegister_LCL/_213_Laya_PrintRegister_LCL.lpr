program _213_Laya_PrintRegister_LCL;
// ============================================================================
//  Print register - Lazarus/LCL port of _213_Laya_PrintRegister. Four halftone
//  plates, one black mask; nudge a plate with the arrow keys and the dots step
//  out of the black plate's cells, which the 6x loupe in the corner shows.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _213_Laya_PrintRegister_LCL_Frm;

begin
  Application.Title := '印刷套色 · 四块版差多少（LCL）';
  Application.Initialize;
  Application.CreateForm(TLayaPrintForm, LayaPrintForm);
  Application.Run;
end.