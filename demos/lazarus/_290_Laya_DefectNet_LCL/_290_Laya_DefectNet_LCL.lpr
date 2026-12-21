program _290_Laya_DefectNet_LCL;

{$mode objfpc}{$H+}

// Three complaints, three tickets, one raw material lot. Wiring material lots to
// machines, lines and customers turns three separate hunts into one containment
// decision that stops three machines instead of five.

uses
  Interfaces, Forms,
  _290_Laya_DefectNet_LCL_Frm;

begin
  Application.Title := 'Laya DefectNet (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaDefectNetForm, LayaDefectNetForm);
  Application.Run;
end.
