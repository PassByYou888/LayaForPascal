program _277_Laya_TernaryMix;
// ============================================================================
//  _277_Laya_TernaryMix - 三种料配不出好坯，试片全裂
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  TernaryMix in 'TernaryMix.pas' {TLayaTernaryMixForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaTernaryMixForm, LayaTernaryMixForm);
  Application.Run;
end.
