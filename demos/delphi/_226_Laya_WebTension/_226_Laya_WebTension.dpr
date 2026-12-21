program _226_Laya_WebTension;
// ============================================================================
//  _226_Laya_WebTension - Web tension loop + register error. Drag Kp/Ki.
//  Command line: -selftest  auto tune, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_WebTension_Frm in 'Laya_WebTension_Frm.pas' {LayaWebForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaWebForm, LayaWebForm);
  Application.Run;
end.
