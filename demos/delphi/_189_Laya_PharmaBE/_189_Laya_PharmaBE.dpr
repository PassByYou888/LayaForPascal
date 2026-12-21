program _189_Laya_PharmaBE;
// ============================================================================
//  _189_Laya_PharmaBE - 生物等效性评价 · 2x2 交叉设计的 90% 置信区间（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _189_Laya_PharmaBE_service.json   endpoint settings (editable)
//      _189_Laya_PharmaBE_data.csv      input records (editable, '|' separated)
//      _189_Laya_PharmaBE_run.log       event log
//      _189_Laya_PharmaBE_stats.csv     numbers behind the screen
//      _189_Laya_PharmaBE_screen.png    screenshot written on close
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
  Laya_PharmaBE_Frm in 'Laya_PharmaBE_Frm.pas' {LayaBEForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBEForm, LayaBEForm);
  Application.Run;
end.
