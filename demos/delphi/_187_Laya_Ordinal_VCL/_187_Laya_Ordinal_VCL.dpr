program _187_Laya_Ordinal_VCL;
// ============================================================================
//  _187_Laya_Ordinal_VCL - laya score answers, read as ordinal statistics.
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Every file it touches lives next to the exe:
//
//      _187_Laya_Ordinal_VCL_service.json   endpoint settings (editable)
//      _187_Laya_Ordinal_VCL_data.csv       level|text set, level 0/1/2
//      _187_Laya_Ordinal_VCL_run.log        event log
//      _187_Laya_Ordinal_VCL_stats.csv      summary + per sample distribution
//      _187_Laya_Ordinal_VCL_screen.png     screenshot written on close
//
//  Command line:
//      -selftest    attach, evaluate, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Ordinal_VCL_Frm in 'Laya_Ordinal_VCL_Frm.pas' {LayaOrdForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaOrdForm, LayaOrdForm);
  Application.Run;
end.
