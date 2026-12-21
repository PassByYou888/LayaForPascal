program _230_Laya_WaferDispatch_LCL;

{$mode objfpc}{$H+}

// Twelve lots, three litho machines with efficiencies 1.00, 0.85 and 1.15. EDD
// gives a makespan of 17.9 hours with two tardy lots and a weighted tardiness of
// 5.8, against 25.1 for FIFO and 17.0 for CR on the same data, so the rule choice
// alone moves the cost fourfold. Drag any bar to see what a manual insertion buys.

uses
  Interfaces, Forms,
  _230_Laya_WaferDispatch_LCL_Frm;

begin
  Application.Title := 'Laya WaferDispatch (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaWaferForm, LayaWaferForm);
  Application.Run;
end.
