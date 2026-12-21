program _257_Laya_Scale;
// ============================================================================
//  _257_Laya_Scale - 十家供货商，谁的箱子里在缺斤
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Scale_Frm in 'Laya_Scale_Frm.pas' {TLayaScaleForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaScaleForm, LayaScaleForm);
  Application.Run;
end.
