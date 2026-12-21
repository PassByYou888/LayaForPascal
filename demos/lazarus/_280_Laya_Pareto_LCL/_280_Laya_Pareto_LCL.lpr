program _280_Laya_Pareto_LCL;

{$mode objfpc}{$H+}

// A Pareto chart of eight repair fault categories: the first four carry 78
// percent of the work orders, so stocking all eight equally buries the capital
// in parts that never move.

uses
  Interfaces, Forms,
  _280_Laya_Pareto_LCL_Frm;

begin
  Application.Title := 'Laya Pareto (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaParetoForm, LayaParetoForm);
  Application.Run;
end.
