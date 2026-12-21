program _293_Laya_Euler_LCL;

{$mode objfpc}{$H+}

// Three non destructive stations, one Euler diagram. Only the pieces all three
// stations flagged are real defects, so the two vote rule keeps every defect and
// drops most of the false alarms that were drowning the review bench.

uses
  Interfaces, Forms,
  _293_Laya_Euler_LCL_Frm;

begin
  Application.Title := 'Laya Euler (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaEulerForm, LayaEulerForm);
  Application.Run;
end.
