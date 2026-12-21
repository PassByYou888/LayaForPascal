program _269_Laya_Oven_LCL;

{$mode objfpc}{$H+}

// A temperature-by-dwell-time pass-rate heat map: the inherited 180 C for 20
// minutes sits outside the stable green zone, and only a two-stage cure meets
// quality, energy and throughput at once.

uses
  Interfaces, Forms,
  _269_Laya_Oven_LCL_Frm;

begin
  Application.Title := 'Laya Oven (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaOvenForm, LayaOvenForm);
  Application.Run;
end.
