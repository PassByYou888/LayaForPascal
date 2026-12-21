program _274_Laya_Fulfill;
// ============================================================================
//  _274_Laya_Fulfill - 电商大促履约卡点
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Fulfill in 'Fulfill.pas' {TLayaFulfillForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaFulfillForm, LayaFulfillForm);
  Application.Run;
end.
