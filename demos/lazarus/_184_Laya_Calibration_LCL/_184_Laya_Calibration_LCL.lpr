program _184_Laya_Calibration_LCL;
// ============================================================================
//  Lazarus / LCL front end for the calibration study.
//
//  The form and every widget come from _184_Laya_Calibration_LCL_Frm.lfm - no
//  control is created in code. See the unit header for the statistics and for
//  the runtime files the demo owns.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _184_Laya_Calibration_LCL_Frm;

begin
  Application.Title := '置信度校准 · laya 概率的可靠性检验';
  Application.Initialize;
  Application.CreateForm(TLayaCalibForm, LayaCalibForm);
  Application.Run;
end.
