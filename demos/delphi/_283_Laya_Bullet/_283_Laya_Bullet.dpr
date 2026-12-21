program _283_Laya_Bullet;
// ============================================================================
//  _283_Laya_Bullet - 12 家门店人效不达标，其实是工时记错了
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Bullet in 'Bullet.pas' {TLayaBulletForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBulletForm, LayaBulletForm);
  Application.Run;
end.
