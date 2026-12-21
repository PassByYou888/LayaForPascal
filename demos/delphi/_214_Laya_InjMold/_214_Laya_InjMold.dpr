program _214_Laya_InjMold;
// ============================================================================
//  _214_Laya_InjMold - 注塑调机 · 试模点落在哪
//
//  Two knobs fight each other: low packing pressure gives short shots, high
//  pressure gives flash, hot melt gives sink marks, cold melt gives weld lines.
//  The window shows the real reject-rate response surface and every evaluation
//  is one shot on the machine. Nelder-Mead and BOBYQA start from the same
//  point; the one that reaches 2% in fewer shots wins.
//  Engine: Z.Learn.NLOPT (X:\Learn).
//
//  Command line: -selftest  run both optimizers, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_InjMold_Frm in 'Laya_InjMold_Frm.pas' {LayaInjForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaInjForm, LayaInjForm);
  Application.Run;
end.
