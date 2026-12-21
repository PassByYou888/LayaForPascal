program _285_Laya_Cusum_LCL;

{$mode objfpc}{$H+}

// A bath that drifts 0.01 mol/L every twelve hours never leaves a three sigma
// point chart. The cumulative sum keeps adding the small deviations, climbs
// steadily and trips the boundary 34 hours before any single point touches a
// limit. Use the chart that matches the shift size you must detect.

uses
  Interfaces, Forms,
  _285_Laya_Cusum_LCL_Frm;

begin
  Application.Title := 'Laya Cusum (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaCusumForm, LayaCusumForm);
  Application.Run;
end.
