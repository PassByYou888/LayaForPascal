program _291_Laya_ClusterMap;
// ============================================================================
//  _291_Laya_ClusterMap - _291_Laya_ClusterMap
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  ClusterMap in 'ClusterMap.pas' {TLayaClusterMapForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaClusterMapForm, LayaClusterMapForm);
  Application.Run;
end.
