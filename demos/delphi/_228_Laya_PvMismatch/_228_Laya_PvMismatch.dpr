program _228_Laya_PvMismatch;
// ============================================================================
//  _228_Laya_PvMismatch - PV string mismatch: click substrings, single diode
//  model with bypass diodes, global MPPT scan vs local maxima.
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_PvMismatch_Frm in 'Laya_PvMismatch_Frm.pas' {LayaPvForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaPvForm, LayaPvForm);
  Application.Run;
end.
