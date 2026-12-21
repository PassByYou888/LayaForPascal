program _295_Laya_ParCoord_LCL;

{$mode objfpc}{$H+}

// Eight sintering parameters, one hundred and eighty batches, one polyline per
// batch. Every bespoke control chart passes, yet three pairs of parameters leave a
// hidden joint window together; the parallel coordinates plot shows where the
// polylines knot and why only the joint windows catch every defective batch.

uses
  Interfaces, Forms,
  _295_Laya_ParCoord_LCL_Frm;

begin
  Application.Title := 'Laya ParCoord (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaParCoordForm, LayaParCoordForm);
  Application.Run;
end.
