program _272_Laya_UsedCar_LCL;

{$mode objfpc}{$H+}

// A used-car dealer prices a trade-in with two flat tables; a two-dimensional
// kernel density of 500 past deals shows the target car sits outside the
// mainstream band, so the discount must be read off the contour density.

uses
  Interfaces, Forms,
  _272_Laya_UsedCar_LCL_Frm;

begin
  Application.Title := 'Laya UsedCar (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaUsedCarForm, LayaUsedCarForm);
  Application.Run;
end.
