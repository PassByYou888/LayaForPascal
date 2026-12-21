program _241_Laya_AgvDeadlock;
// ============================================================================
//  _241_Laya_AgvDeadlock - AGV 死锁：三种避让规则的吞吐代价
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_AgvDeadlock_Frm in 'Laya_AgvDeadlock_Frm.pas' {TLayaAgvForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaAgvForm, LayaAgvForm);
  Application.Run;
end.
