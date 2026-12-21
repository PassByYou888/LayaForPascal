program _267_Laya_Sku_LCL;

{$mode objfpc}{$H+}

// A bubble scatter with four quadrants: 300 SKUs on 46 square metres of shelf,
// x is monthly units on a log axis, y is margin, bubble area is shelf area taken.

uses
  Interfaces, Forms,
  _267_Laya_Sku_LCL_Frm;

begin
  Application.Title := 'Laya Sku (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaSkuForm, LayaSkuForm);
  Application.Run;
end.
