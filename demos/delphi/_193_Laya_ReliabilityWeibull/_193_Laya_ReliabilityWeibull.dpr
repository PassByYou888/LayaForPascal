program _193_Laya_ReliabilityWeibull;
// ============================================================================
//  _193_Laya_ReliabilityWeibull - 可靠性分析 · Weibull 极大似然与保修预测（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _193_Laya_ReliabilityWeibull_service.json   endpoint settings (editable)
//      _193_Laya_ReliabilityWeibull_data.csv      input records (editable, '|' separated)
//      _193_Laya_ReliabilityWeibull_run.log       event log
//      _193_Laya_ReliabilityWeibull_stats.csv     numbers behind the screen
//      _193_Laya_ReliabilityWeibull_screen.png    screenshot written on close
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
  Laya_Reliability_Frm in 'Laya_Reliability_Frm.pas' {LayaReliabilityForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaReliabilityForm, LayaReliabilityForm);
  Application.Run;
end.
