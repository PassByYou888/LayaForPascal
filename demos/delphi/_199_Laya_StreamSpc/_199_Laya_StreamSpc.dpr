program _199_Laya_StreamSpc;
// ============================================================================
//  _199_Laya_StreamSpc - 在线流控看板 · 数据一片一片进来（VCL）
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _199_Laya_StreamSpc_service.json   endpoint settings (editable)
//      _199_Laya_StreamSpc_data.csv      input records (editable, '|' separated)
//      _199_Laya_StreamSpc_run.log       event log
//      _199_Laya_StreamSpc_stats.csv     numbers behind the screen
//      _199_Laya_StreamSpc_screen.png    screenshot written on close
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
  Laya_StreamSpc_Frm in 'Laya_StreamSpc_Frm.pas' {LayaStreamForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaStreamForm, LayaStreamForm);
  Application.Run;
end.
