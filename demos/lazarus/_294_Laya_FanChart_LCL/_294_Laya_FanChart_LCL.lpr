program _294_Laya_FanChart_LCL;

{$mode objfpc}{$H+}

// Fourteen activities, three point estimates each, ten thousand triangular Monte
// Carlo runs. Bidding the sum of the most likely values leaves a one in four
// chance of finishing on time; the fan chart shows where eighty percent actually
// sits, and why the flat twenty percent buffer breaks the bid ceiling.

uses
  Interfaces, Forms,
  _294_Laya_FanChart_LCL_Frm;

begin
  Application.Title := 'Laya FanChart (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaFanChartForm, LayaFanChartForm);
  Application.Run;
end.
