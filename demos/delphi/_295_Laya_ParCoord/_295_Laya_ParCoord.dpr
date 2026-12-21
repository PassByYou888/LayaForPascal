program _295_Laya_ParCoord;
// ============================================================================
//  _295_Laya_ParCoord - 八个参数各自都合格，组合起来却出废品（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  ParCoord in 'ParCoord.pas' {TLayaParCoordForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaParCoordForm, LayaParCoordForm);
  Application.Run;
end.
