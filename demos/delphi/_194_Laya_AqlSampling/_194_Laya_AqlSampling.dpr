program _194_Laya_AqlSampling;
// ============================================================================
//  _194_Laya_AqlSampling - 来料检验 · 抽样方案与 OC 曲线（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _194_Laya_AqlSampling_service.json   endpoint settings (editable)
//      _194_Laya_AqlSampling_data.csv      input records (editable, '|' separated)
//      _194_Laya_AqlSampling_run.log       event log
//      _194_Laya_AqlSampling_stats.csv     numbers behind the screen
//      _194_Laya_AqlSampling_screen.png    screenshot written on close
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
  Laya_AqlSampling_Frm in 'Laya_AqlSampling_Frm.pas' {LayaAqlForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaAqlForm, LayaAqlForm);
  Application.Run;
end.
