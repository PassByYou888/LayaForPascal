program _218_Laya_BlendFormula;
// ============================================================================
//  _218_Laya_BlendFormula - 复配配方 · 三种料怎么配才不苦
//
//  Three components fight each other: sweetener raises bitterness when the
//  acid is low, solids thin the body, and every percent has a price. The
//  ternary map colours the mouthfeel score, greys out over-budget mixes, and
//  COBYLA searches the constrained optimum (sum 100, each 5-70, cost <= cap).
//
//  Command line: -selftest  optimise, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_BlendFormula_Frm in 'Laya_BlendFormula_Frm.pas' {LayaBlendForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBlendForm, LayaBlendForm);
  Application.Run;
end.