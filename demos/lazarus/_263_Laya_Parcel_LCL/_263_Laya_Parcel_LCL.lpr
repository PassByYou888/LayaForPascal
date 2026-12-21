program _263_Laya_Parcel_LCL;

{$mode objfpc}{$H+}

// A 42 day calendar heat map of parcels arrived over daily capacity, with peak
// load and annual cost compared across three staffing plans.

uses
  Interfaces, Forms,
  _263_Laya_Parcel_LCL_Frm;

begin
  Application.Title := 'Laya Parcel (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaParcelForm, LayaParcelForm);
  Application.Run;
end.
