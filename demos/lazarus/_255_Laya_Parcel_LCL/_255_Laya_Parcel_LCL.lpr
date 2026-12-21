program _255_Laya_Parcel_LCL;

{$mode objfpc}{$H+}

// Parcel station overflow: a wall of 416 cells coloured by dwell time, the floor
// pile beside it, and three fixes judged against the 60-parcel and 1.2-day limits.

uses
  Interfaces, Forms,
  _255_Laya_Parcel_LCL_Frm;

begin
  Application.Title := 'Laya Parcel (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaParcelForm, LayaParcelForm);
  Application.Run;
end.
