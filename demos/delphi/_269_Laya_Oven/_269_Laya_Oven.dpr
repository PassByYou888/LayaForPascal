program _269_Laya_Oven;
// ============================================================================
//  _269_Laya_Oven - 烘干炉的工艺窗口，凭老师傅一句话在赌
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Oven_Frm in 'Laya_Oven_Frm.pas' {TLayaOvenForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaOvenForm, LayaOvenForm);
  Application.Run;
end.
