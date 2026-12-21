program _258_Laya_Shelf_LCL;

{$mode objfpc}{$H+}

// A 120 sqm supermarket: two treemaps compare the current shelf split with a
// yield-based replan, and three bars show the monthly gain each layout buys.

uses
  Interfaces, Forms,
  _258_Laya_Shelf_LCL_Frm;

begin
  Application.Title := 'Laya Shelf (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaShelfForm, LayaShelfForm);
  Application.Run;
end.
