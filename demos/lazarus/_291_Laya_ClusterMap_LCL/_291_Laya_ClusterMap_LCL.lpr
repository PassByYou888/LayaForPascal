program _291_Laya_ClusterMap_LCL;

{$mode objfpc}{$H+}

// Forty eight machines, five process parameters, three real process families.
// The heat map rows are ordered by average linkage clustering, so the recipes
// follow what the machines actually do instead of how the list is printed.

uses
  Interfaces, Forms,
  _291_Laya_ClusterMap_LCL_Frm;

begin
  Application.Title := 'Laya ClusterMap (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaClusterMapForm, LayaClusterMapForm);
  Application.Run;
end.
