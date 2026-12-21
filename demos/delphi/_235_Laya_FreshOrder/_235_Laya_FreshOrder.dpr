program _235_Laya_FreshOrder;
// ============================================================================
//  _235_Laya_FreshOrder - 生鲜叶菜日订货：两期报童模型 + 损耗
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_FreshOrder_Frm in 'Laya_FreshOrder_Frm.pas' {TLayaFreshForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaFreshForm, LayaFreshForm);
  Application.Run;
end.
