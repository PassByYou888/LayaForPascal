program _252_Laya_Bus;
// ============================================================================
//  _252_Laya_Bus - 公交运行图·一条线几辆车才不吊门
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Bus_Frm in 'Laya_Bus_Frm.pas' {TLayaBusForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBusForm, LayaBusForm);
  Application.Run;
end.
