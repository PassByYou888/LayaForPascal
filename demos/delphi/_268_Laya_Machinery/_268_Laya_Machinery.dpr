program _268_Laya_Machinery;
// ============================================================================
//  _268_Laya_Machinery - 8 个指标挑一台空压机，最后选了最便宜的
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Machinery_Frm in 'Laya_Machinery_Frm.pas' {TLayaMachineryForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaMachineryForm, LayaMachineryForm);
  Application.Run;
end.
