program _191_Laya_Survival;
// ============================================================================
//  _191_Laya_Survival - 生存分析 · Kaplan-Meier 与分层 log-rank（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _191_Laya_Survival_service.json   endpoint settings (editable)
//      _191_Laya_Survival_data.csv      input records (editable, '|' separated)
//      _191_Laya_Survival_run.log       event log
//      _191_Laya_Survival_stats.csv     numbers behind the screen
//      _191_Laya_Survival_screen.png    screenshot written on close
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
  Laya_Survival_Frm in 'Laya_Survival_Frm.pas' {LayaSurvForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSurvForm, LayaSurvForm);
  Application.Run;
end.
