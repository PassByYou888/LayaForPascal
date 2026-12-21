program _218_Laya_BlendFormula_LCL;
// ============================================================================
//  Blend formula - Lazarus/LCL port of _218_Laya_BlendFormula. A ternary map of
//  the three-component beverage blend, colour = mouthfeel score, grey hatch =
//  over budget, plus an exhaustive grid and a NLopt COBYLA search inside the
//  5-70 % / 19 yuan-kg constraints.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _218_Laya_BlendFormula_LCL_Frm;

begin
  Application.Title := 'Blend formula - three components without bitterness (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaBlendForm, LayaBlendForm);
  Application.Run;
end.
