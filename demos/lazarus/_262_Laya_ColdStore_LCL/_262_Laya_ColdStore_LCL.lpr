program _262_Laya_ColdStore_LCL;

{$mode objfpc}{$H+}

// Isometric slot map of 96 pallet positions: block height is how busy a slot is,
// colour is its ABC class, and the door sits at the near end of the grid.

uses
  Interfaces, Forms,
  _262_Laya_ColdStore_LCL_Frm;

begin
  Application.Title := 'Laya ColdStore (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaColdStoreForm, LayaColdStoreForm);
  Application.Run;
end.
