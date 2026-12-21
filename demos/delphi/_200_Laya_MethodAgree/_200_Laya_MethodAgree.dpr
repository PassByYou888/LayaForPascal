program _200_Laya_MethodAgree;
// ============================================================================
//  _200_Laya_MethodAgree - 方法学比对 · Bland-Altman 与分级 kappa（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _200_Laya_MethodAgree_service.json   endpoint settings (editable)
//      _200_Laya_MethodAgree_data.csv      input records (editable, '|' separated)
//      _200_Laya_MethodAgree_run.log       event log
//      _200_Laya_MethodAgree_stats.csv     numbers behind the screen
//      _200_Laya_MethodAgree_screen.png    screenshot written on close
//
//  Command line:
//      -selftest    attach, run the analysis, screenshot, close
//
//  The analysis itself is local maths (Laya.Stat / Laya.Chart). laya is asked
//  only for the judgement a formula cannot make - whether a free-text record
//  carries a flag - and the window shows both the flagged and unflagged result,
//  because a model suggestion is not a regulatory decision.
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_MethodAgree_Frm in 'Laya_MethodAgree_Frm.pas' {LayaAgreeForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaAgreeForm, LayaAgreeForm);
  Application.Run;
end.
