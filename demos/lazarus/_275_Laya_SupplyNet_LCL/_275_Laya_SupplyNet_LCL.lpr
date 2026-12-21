program _275_Laya_SupplyNet_LCL;

{$mode objfpc}{$H+}

// A seventeen-node supply network with an Edmonds-Karp min-cut and an exhaustive
// two-edge failure sweep: resilience means the line still gets parts after N-2.

uses
  Interfaces, Forms,
  _275_Laya_SupplyNet_LCL_Frm;

begin
  Application.Title := 'Laya SupplyNet (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaSupplyNetForm, LayaSupplyNetForm);
  Application.Run;
end.
