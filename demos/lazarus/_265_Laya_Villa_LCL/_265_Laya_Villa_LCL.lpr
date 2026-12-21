program _265_Laya_Villa_LCL;

{$mode objfpc}{$H+}

// A Voronoi partition of the service map: each region is one pickup point's real
// catchment, so an oversized or crowded region shows which site has to move.

uses
  Interfaces, Forms,
  _265_Laya_Villa_LCL_Frm;

begin
  Application.Title := 'Laya Villa (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaVillaForm, LayaVillaForm);
  Application.Run;
end.
