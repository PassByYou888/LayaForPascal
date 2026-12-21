program _284_Laya_Dumbbell_LCL;

{$mode objfpc}{$H+}

// Eight kilns, three lines really improved and four went backwards. The plant
// total fell only because high energy output was cut. A dumbbell chart makes the
// per line change itself the subject, so a structural effect cannot pose as a
// retrofit win.

uses
  Interfaces, Forms,
  _284_Laya_Dumbbell_LCL_Frm;

begin
  Application.Title := 'Laya Dumbbell (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaDumbbellForm, LayaDumbbellForm);
  Application.Run;
end.
