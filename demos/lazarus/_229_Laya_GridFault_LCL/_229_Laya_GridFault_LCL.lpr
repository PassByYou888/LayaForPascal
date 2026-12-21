program _229_Laya_GridFault_LCL;

{$mode objfpc}{$H+}

// A 10 kV feeder with twelve sections in series: cable head breakdown in S9, the
// fault terminal units of S10 to S12 are offline, and the calls taken in the ten
// minute window are two real complaints plus two unrelated questions. Overcurrent
// alone leaves S9 to S12 nearly tied; the calls alone drop the quiet laterals.
// Fusing both likelihoods puts S9 at eighty eight percent, which is dispatchable.

uses
  Interfaces, Forms,
  _229_Laya_GridFault_LCL_Frm;

begin
  Application.Title := 'Laya GridFault (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaGridFaultForm, LayaGridFaultForm);
  Application.Run;
end.
