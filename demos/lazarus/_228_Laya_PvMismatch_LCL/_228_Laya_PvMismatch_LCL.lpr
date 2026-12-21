program _228_Laya_PvMismatch_LCL;

{$mode objfpc}{$H+}

// Twenty modules, three substrings each, twelve hundred cells in series. Shade one
// substring and its bypass diode conducts, the IV curve grows a step, and the P-V
// curve grows a second local maximum. The sweep finds the true global peak, the
// loss against the clean baseline is what a purlin shadow really costs, and the
// count of local maxima says whether a hill climbing inverter will get stuck.

uses
  Interfaces, Forms,
  _228_Laya_PvMismatch_LCL_Frm;

begin
  Application.Title := 'Laya PvMismatch (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaPvMismatchForm, LayaPvMismatchForm);
  Application.Run;
end.
