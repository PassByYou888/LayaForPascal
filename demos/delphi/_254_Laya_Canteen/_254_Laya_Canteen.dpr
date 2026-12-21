program _254_Laya_Canteen;
// ============================================================================
//  _254_Laya_Canteen - 食堂错峰·2400 人 20 个窗口怎么排
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Canteen_Frm in 'Laya_Canteen_Frm.pas' {TLayaCanteenForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCanteenForm, LayaCanteenForm);
  Application.Run;
end.
