program _276_Laya_StoreSlope_LCL;

{$mode objfpc}{$H+}

// A slopegraph of twelve stores before and after a forced delivery rollout: the
// channel mix arithmetic, not the order volume, decides who goes under.

uses
  Interfaces, Forms,
  _276_Laya_StoreSlope_LCL_Frm;

begin
  Application.Title := 'Laya StoreSlope (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaStoreSlopeForm, LayaStoreSlopeForm);
  Application.Run;
end.
