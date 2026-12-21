program _246_Laya_Tolstack;
// ============================================================================
//  _246_Laya_Tolstack - 公差 · 薄了还是厚了
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Tolstack_Frm in 'Laya_Tolstack_Frm.pas' {TLayaTolstackForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaTolstackForm, LayaTolstackForm);
  Application.Run;
end.
