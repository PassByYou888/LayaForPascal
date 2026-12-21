program _290_Laya_DefectNet;
// ============================================================================
//  _290_Laya_DefectNet - _290_Laya_DefectNet
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  DefectNet in 'DefectNet.pas' {TLayaDefectNetForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaDefectNetForm, LayaDefectNetForm);
  Application.Run;
end.
