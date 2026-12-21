program _278_Laya_Fishbone_LCL;

{$mode objfpc}{$H+}

// A quantitative fishbone: every bone carries its measured deviation and its
// share of the defect rate, and a 5Why chain walks the heaviest bone down to
// the calibration rule that started the problem.

uses
  Interfaces, Forms,
  _278_Laya_Fishbone_LCL_Frm;

begin
  Application.Title := 'Laya Fishbone (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaFishboneForm, LayaFishboneForm);
  Application.Run;
end.
