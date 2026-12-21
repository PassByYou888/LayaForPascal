program _250_Laya_Parking_LCL;

{$mode objfpc}{$H+}

// Parking overflow demo: 42 ground bays against 48 cars over 200 simulated days,
// compared with a 12-bay kerbside option and a 24-bay stacker rack.

uses
  Interfaces, Forms,
  _250_Laya_Parking_LCL_Frm;

begin
  Application.Title := 'Laya Parking (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaParkingForm, LayaParkingForm);
  Application.Run;
end.
