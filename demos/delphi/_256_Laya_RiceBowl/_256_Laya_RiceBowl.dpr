program _256_Laya_RiceBowl;
// ============================================================================
//  _256_Laya_RiceBowl - 一份 28 元的盖饭，老板到底到手几块
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_RiceBowl_Frm in 'Laya_RiceBowl_Frm.pas' {TLayaRiceBowlForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRiceBowlForm, LayaRiceBowlForm);
  Application.Run;
end.
