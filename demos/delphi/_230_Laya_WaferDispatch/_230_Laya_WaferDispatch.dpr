program _230_Laya_WaferDispatch;
// ============================================================================
//  _230_Laya_WaferDispatch - 晶圆厂三台光刻机的派工台：拖甘特条改派工
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_WaferDispatch_Frm in 'Laya_WaferDispatch_Frm.pas' {LayaWaferForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaWaferForm, LayaWaferForm);
  Application.Run;
end.
