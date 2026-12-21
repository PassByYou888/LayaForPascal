program _195_Laya_ErlangC;
// ============================================================================
//  _195_Laya_ErlangC - 坐席容量 · Erlang C 排队决策（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _195_Laya_ErlangC_data.csv      input records (editable, '|' separated)
//      _195_Laya_ErlangC_run.log       event log
//      _195_Laya_ErlangC_stats.csv     numbers behind the screen
//      _195_Laya_ErlangC_screen.png    screenshot written on close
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
  Laya_ErlangC_Frm in 'Laya_ErlangC_Frm.pas' {LayaErlangForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaErlangForm, LayaErlangForm);
  Application.Run;
end.
