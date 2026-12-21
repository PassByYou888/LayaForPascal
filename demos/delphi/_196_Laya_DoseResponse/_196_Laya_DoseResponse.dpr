program _196_Laya_DoseResponse;
// ============================================================================
//  _196_Laya_DoseResponse - 剂量反应 · 4PL 曲线拟合（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _196_Laya_DoseResponse_data.csv      input records (editable, '|' separated)
//      _196_Laya_DoseResponse_run.log       event log
//      _196_Laya_DoseResponse_stats.csv     numbers behind the screen
//      _196_Laya_DoseResponse_screen.png    screenshot written on close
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
  Laya_DoseResponse_Frm in 'Laya_DoseResponse_Frm.pas' {LayaDoseForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaDoseForm, LayaDoseForm);
  Application.Run;
end.
