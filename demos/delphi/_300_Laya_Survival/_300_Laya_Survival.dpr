program _300_Laya_Survival;
// ============================================================================
//  _300_Laya_Survival - 平均寿命是骗人的
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Survival in 'Survival.pas' {TLayaSurvivalForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSurvivalForm, LayaSurvivalForm);
  Application.Run;
end.
