program _274_Laya_Fulfill_LCL;

{$mode objfpc}{$H+}

// A seven-stage fulfilment line shown as a swimlane time chart: only the wave
// release plan whose last wave clears the carrier cutoff ships everything today.

uses
  Interfaces, Forms,
  _274_Laya_Fulfill_LCL_Frm;

begin
  Application.Title := 'Laya Fulfill (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaFulfillForm, LayaFulfillForm);
  Application.Run;
end.
