program _184_Laya_Calibration_VCL;
// ============================================================================
//  _184_Laya_Calibration_VCL - confidence calibration view for the laya engine.
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _184_Laya_Calibration_VCL_service.json   endpoint settings (editable)
//      _184_Laya_Calibration_VCL_data.csv      gold|text evaluation set
//      _184_Laya_Calibration_VCL_run.log       event log
//      _184_Laya_Calibration_VCL_stats.csv     summary + per bucket numbers
//      _184_Laya_Calibration_VCL_screen.png    screenshot written on close
//
//  Command line:
//      -selftest    attach, calibrate, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Calibration_VCL_Frm in 'Laya_Calibration_VCL_Frm.pas' {LayaCalibForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCalibForm, LayaCalibForm);
  Application.Run;
end.
