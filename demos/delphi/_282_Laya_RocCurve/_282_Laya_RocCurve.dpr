program _282_Laya_RocCurve;
// ============================================================================
//  _282_Laya_RocCurve - 反欺诈模型 AUC 0.86，阈值定错白赔 175 万（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  RocCurve in 'RocCurve.pas' {TLayaRocCurveForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRocCurveForm, LayaRocCurveForm);
  Application.Run;
end.
