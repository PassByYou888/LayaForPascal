program _249_Laya_Roster_LCL;

{$mode objfpc}{$H+}

// Shift roster demo: 7 days x 3 shifts, greedy + 300 random restarts against
// the house rules. Build with lazbuild against _249_Laya_Roster_LCL.lpi.

uses
  Interfaces, Forms,
  _249_Laya_Roster_LCL_Frm;

begin
  Application.Title := 'Laya Roster (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaRosterForm, LayaRosterForm);
  Application.Run;
end.
