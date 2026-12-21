program _244_Laya_ColorMatch;
// ============================================================================
//  _244_Laya_ColorMatch - 配色 · 三只染料配出来
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ColorMatch_Frm in 'Laya_ColorMatch_Frm.pas' {TLayaColorForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaColorForm, LayaColorForm);
  Application.Run;
end.
