program _240_Laya_VentBalance;
// ============================================================================
//  _240_Laya_VentBalance - 矿井风网按需分风：加风窗换来多少电
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_VentBalance_Frm in 'Laya_VentBalance_Frm.pas' {TLayaVentForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaVentForm, LayaVentForm);
  Application.Run;
end.
