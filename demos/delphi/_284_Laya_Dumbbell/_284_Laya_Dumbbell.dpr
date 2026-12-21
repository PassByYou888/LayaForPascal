program _284_Laya_Dumbbell;
// ============================================================================
//  _284_Laya_Dumbbell - 8 条产线能耗有升有降，节能奖该发给谁
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Dumbbell in 'Dumbbell.pas' {TLayaDumbbellForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaDumbbellForm, LayaDumbbellForm);
  Application.Run;
end.
