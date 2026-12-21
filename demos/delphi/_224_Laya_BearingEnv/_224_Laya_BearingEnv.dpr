program _224_Laya_BearingEnv;
// ============================================================================
//  _224_Laya_BearingEnv - Bearing envelope spectrum diagnosis
//
//  A synthetic accelerometer record (noise + shaft harmonics + repetitive
//  impacts), band-passed in the frequency domain, rectified, low-passed and
//  FFT'd again. Drag the band edges and the alarm threshold; BPFO / BPFI lines
//  either stand up out of the noise floor or they do not.
//
//  Command line: -selftest  auto band, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_BearingEnv_Frm in 'Laya_BearingEnv_Frm.pas' {LayaBearingForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBearingForm, LayaBearingForm);
  Application.Run;
end.
