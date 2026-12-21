program _254_Laya_Canteen_LCL;

{$mode objfpc}{$H+}

// Staggered lunch: sixty lines of forty students, a queue curve per minute, and
// three release plans judged against the 15-minute queue and the 12:50 finish.

uses
  Interfaces, Forms,
  _254_Laya_Canteen_LCL_Frm;

begin
  Application.Title := 'Laya Canteen (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaCanteenForm, LayaCanteenForm);
  Application.Run;
end.
