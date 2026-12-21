program _297_Laya_AcfDiag;
// ============================================================================
//  _297_Laya_AcfDiag - 控制图只说失控，说不出为什么失控（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  AcfDiag in 'AcfDiag.pas' {TLayaAcfDiagForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaAcfDiagForm, LayaAcfDiagForm);
  Application.Run;
end.
