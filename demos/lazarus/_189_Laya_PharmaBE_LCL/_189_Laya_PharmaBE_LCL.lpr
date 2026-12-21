program _189_Laya_PharmaBE_LCL;
// ============================================================================
//  Bioequivalence on a 2x2 crossover - Lazarus/LCL port of the VCL demo _189.
//  The 90% CI of the geometric mean ratio comes from a linear model on log AUC;
//  laya only reads the free-text deviation notes.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _189_Laya_PharmaBE_LCL_Frm;

begin
  Application.Title := '生物等效性 · 90% 置信区间';
  Application.Initialize;
  Application.CreateForm(TLayaBEForm, LayaBEForm);
  Application.Run;
end.
