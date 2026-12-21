program _259_Laya_Charger_LCL;

{$mode objfpc}{$H+}

// 24 charging sockets against the evening e-bike peak: a 24-slot polar rose with
// the socket capacity as a dashed circle, and three fixes judged on peak load and
// waiting time.

uses
  Interfaces, Forms,
  _259_Laya_Charger_LCL_Frm;

begin
  Application.Title := 'Laya Charger (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaChargerForm, LayaChargerForm);
  Application.Run;
end.
