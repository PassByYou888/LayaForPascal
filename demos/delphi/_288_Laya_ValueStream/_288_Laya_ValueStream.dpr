program _288_Laya_ValueStream;
// ============================================================================
//  _288_Laya_ValueStream - 订单走 23 天，真正加工只有 4.2 小时
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  ValueStream in 'ValueStream.pas' {TLayaValueStreamForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaValueStreamForm, LayaValueStreamForm);
  Application.Run;
end.
