program _271_Laya_Radar_LCL;

{$mode objfpc}{$H+}

// A radar chart of six bidders on six maintenance capabilities: the highest
// average hides the most expensive collapsed corner, so compare total annual cost.

uses
  Interfaces, Forms,
  _271_Laya_Radar_LCL_Frm;

begin
  Application.Title := 'Laya Radar (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaRadarForm, LayaRadarForm);
  Application.Run;
end.
