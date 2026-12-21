program _251_Laya_Lift_LCL;

{$mode objfpc}{$H+}

// Retro-fit lift cost sharing: four splits against twelve pain thresholds, and
// the check for whether ten of twelve households would sign.

uses
  Interfaces, Forms,
  _251_Laya_Lift_LCL_Frm;

begin
  Application.Title := 'Laya Lift (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaLiftForm, LayaLiftForm);
  Application.Run;
end.
