program _265_Laya_Villa;
// ============================================================================
//  _265_Laya_Villa - 6 个自提点，有人走 1.2 公里，有人排队到楼下
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Villa_Frm in 'Laya_Villa_Frm.pas' {TLayaVillaForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaVillaForm, LayaVillaForm);
  Application.Run;
end.
