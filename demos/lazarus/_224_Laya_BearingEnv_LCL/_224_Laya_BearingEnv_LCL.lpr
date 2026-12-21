program _224_Laya_BearingEnv_LCL;
// ============================================================================
//  Early bearing pitting read out of the vibration envelope spectrum - LCL port.
//  Band-pass the resonance band, rectify, low-pass, FFT the envelope and watch
//  BPFO / BPFI rise out of the noise floor.
//
//  Command line: -selftest   auto-pick the band, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _224_Laya_BearingEnv_LCL_Frm;

begin
  Application.Title := 'Bearing envelope spectrum diagnosis (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaBearingForm, LayaBearingForm);
  Application.Run;
end.
