program _186_Laya_Threshold_VCL;
// ============================================================================
//  _186_Laya_Threshold_VCL - threshold sweep over laya's risk probability.
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Every file it touches lives next to the exe:
//
//      _186_Laya_Threshold_VCL_service.json   endpoint settings (editable)
//      _186_Laya_Threshold_VCL_data.csv       label|text evaluation set
//      _186_Laya_Threshold_VCL_run.log        event log
//      _186_Laya_Threshold_VCL_stats.csv      summary + sweep + per row scores
//      _186_Laya_Threshold_VCL_screen.png     screenshot written on close
//
//  Command line:
//      -selftest    attach, evaluate, park the track bar on the best cut,
//                   screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Threshold_VCL_Frm in 'Laya_Threshold_VCL_Frm.pas' {LayaThresholdForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaThresholdForm, LayaThresholdForm);
  Application.Run;
end.
