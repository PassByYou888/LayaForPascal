program _297_Laya_AcfDiag_LCL;

{$mode objfpc}{$H+}

// The control chart shows more than thirty points outside the limits and still
// says nothing about why. The autocorrelation of the same seven hundred and twenty
// readings puts a spike at lag forty eight hours, the two mould sets returning
// every second day, one at lag twenty four where the step inverts, and a small one
// at lag eight, the cleaning pulse. Period, cause, and action, in that order.

uses
  Interfaces, Forms,
  _297_Laya_AcfDiag_LCL_Frm;

begin
  Application.Title := 'Laya AcfDiag (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaAcfDiagForm, LayaAcfDiagForm);
  Application.Run;
end.
