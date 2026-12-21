program _232_Laya_CouponDesign;
// ============================================================================
//  _232_Laya_CouponDesign - 优惠券面额/门槛设计：两个滑杆 + 增量毛利热力图
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  System.Classes, System.SysUtils, Vcl.Forms,
  Laya_CouponDesign_Frm in 'Laya_CouponDesign_Frm.pas' {LayaCouponForm};

begin
  with TStringList.Create do begin Add('boot ' + DateTimeToStr(Now)); SaveToFile('C:\Windows\Temp\d232_boot.txt'); Free; end;
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCouponForm, LayaCouponForm);
  Application.Run;
end.
