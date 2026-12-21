program _190_Laya_SpcCapability;
// ============================================================================
//  _190_Laya_SpcCapability - 过程能力与控制图 · Xbar-R 与 Western Electric 判异（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _190_Laya_SpcCapability_service.json   endpoint settings (editable)
//      _190_Laya_SpcCapability_data.csv      input records (editable, '|' separated)
//      _190_Laya_SpcCapability_run.log       event log
//      _190_Laya_SpcCapability_stats.csv     numbers behind the screen
//      _190_Laya_SpcCapability_screen.png    screenshot written on close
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
  Laya_SpcCapability_Frm in 'Laya_SpcCapability_Frm.pas' {LayaSpcForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSpcForm, LayaSpcForm);
  Application.Run;
end.
