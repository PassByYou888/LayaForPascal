program _279_Laya_EarnedValue;
// ============================================================================
//  _279_Laya_EarnedValue - 项目做到一半，超支还是延期？挣值曲线一句话说清（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  EarnedValue in 'EarnedValue.pas' {TLayaEarnedValueForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaEarnedValueForm, LayaEarnedValueForm);
  Application.Run;
end.
