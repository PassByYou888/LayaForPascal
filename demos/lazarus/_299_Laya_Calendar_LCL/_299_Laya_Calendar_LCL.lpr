program _299_Laya_Calendar_LCL;

{$mode objfpc}{$H+}

// Three hundred and sixty five daily readings of specific power. Twelve monthly
// totals, or fifty two weekly averages, each lose one of the two dimensions that
// carry the answer. The calendar heat map keeps month and weekday together: the
// Sunday column is red all year, the twelfth to sixteenth of August is one
// connected patch, and the leak finally has a date.

uses
  Interfaces, Forms,
  _299_Laya_Calendar_LCL_Frm;

begin
  Application.Title := 'Laya Calendar (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaCalendarForm, LayaCalendarForm);
  Application.Run;
end.
