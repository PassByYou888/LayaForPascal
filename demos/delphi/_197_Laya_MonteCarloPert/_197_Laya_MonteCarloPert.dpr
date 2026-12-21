program _197_Laya_MonteCarloPert;
// ============================================================================
//  _197_Laya_MonteCarloPert - 计划承诺 · 蒙特卡洛 PERT 网络（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _197_Laya_MonteCarloPert_service.json   endpoint settings (editable)
//      _197_Laya_MonteCarloPert_data.csv      input records (editable, '|' separated)
//      _197_Laya_MonteCarloPert_run.log       event log
//      _197_Laya_MonteCarloPert_stats.csv     numbers behind the screen
//      _197_Laya_MonteCarloPert_screen.png    screenshot written on close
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
  Laya_MonteCarloPert_Frm in 'Laya_MonteCarloPert_Frm.pas' {LayaPertForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaPertForm, LayaPertForm);
  Application.Run;
end.
