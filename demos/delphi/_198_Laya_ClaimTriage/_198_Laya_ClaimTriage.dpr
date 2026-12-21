program _198_Laya_ClaimTriage;
// ============================================================================
//  _198_Laya_ClaimTriage - 理赔单证分诊台 · 一条一条判，判完看账（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _198_Laya_ClaimTriage_service.json   endpoint settings (editable)
//      _198_Laya_ClaimTriage_data.csv      input records (editable, '|' separated)
//      _198_Laya_ClaimTriage_run.log       event log
//      _198_Laya_ClaimTriage_stats.csv     numbers behind the screen
//      _198_Laya_ClaimTriage_screen.png    screenshot written on close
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
  Laya_ClaimTriage_Frm in 'Laya_ClaimTriage_Frm.pas' {LayaTriageForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaTriageForm, LayaTriageForm);
  Application.Run;
end.
