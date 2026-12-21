program _279_Laya_EarnedValue_LCL;

{$mode objfpc}{$H+}

// Earned value management on one picture: PV, EV and AC as cumulative curves,
// the two gaps measured as SPI and CPI, and CPI extrapolated to the estimate at
// completion.

uses
  Interfaces, Forms,
  _279_Laya_EarnedValue_LCL_Frm;

begin
  Application.Title := 'Laya EarnedValue (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaEarnedValueForm, LayaEarnedValueForm);
  Application.Run;
end.
