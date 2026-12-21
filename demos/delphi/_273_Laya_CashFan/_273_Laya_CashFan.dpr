program _273_Laya_CashFan;
// ============================================================================
//  _273_Laya_CashFan - 春节压 30 万货，现金撑不撑得住
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  CashFan in 'CashFan.pas' {TLayaCashFanForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCashFanForm, LayaCashFanForm);
  Application.Run;
end.
