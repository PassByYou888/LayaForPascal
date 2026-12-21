program _261_Laya_Bun;
// ============================================================================
//  _261_Laya_Bun - 包子 85 克，今天为什么小了
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Bun_Frm in 'Laya_Bun_Frm.pas' {TLayaBunForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBunForm, LayaBunForm);
  Application.Run;
end.
