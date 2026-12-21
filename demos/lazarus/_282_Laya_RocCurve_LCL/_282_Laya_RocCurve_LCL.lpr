program _282_Laya_RocCurve_LCL;

{$mode objfpc}{$H+}

// AUC 0.86 and the wrong threshold still costs 1.75M a month. AUC only measures
// ranking; the cut point is a money question: a missed fraud costs 2800 CNY while
// a false alarm costs 18, a ratio of 155 to 1.

uses
  Interfaces, Forms,
  _282_Laya_RocCurve_LCL_Frm;

begin
  Application.Title := 'Laya RocCurve (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaRocCurveForm, LayaRocCurveForm);
  Application.Run;
end.
