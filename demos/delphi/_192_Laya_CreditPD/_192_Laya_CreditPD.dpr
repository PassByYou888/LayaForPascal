program _192_Laya_CreditPD;
// ============================================================================
//  _192_Laya_CreditPD - 评分卡监控 · AUC/KS/PSI 与阈值利润（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _192_Laya_CreditPD_service.json   endpoint settings (editable)
//      _192_Laya_CreditPD_data.csv      input records (editable, '|' separated)
//      _192_Laya_CreditPD_run.log       event log
//      _192_Laya_CreditPD_stats.csv     numbers behind the screen
//      _192_Laya_CreditPD_screen.png    screenshot written on close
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
  Laya_CreditPD_Frm in 'Laya_CreditPD_Frm.pas' {LayaCreditForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCreditForm, LayaCreditForm);
  Application.Run;
end.
