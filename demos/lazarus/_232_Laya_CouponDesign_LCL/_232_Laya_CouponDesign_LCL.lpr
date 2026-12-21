program _232_Laya_CouponDesign_LCL;
// ============================================================================
//  Coupon face and threshold design over an incremental-margin heat map - LCL.
//  Two sliders drive a logit demand model; the best cell inside the monthly
//  coupon budget is marked on the 12x31 grid.
//
//  Command line: -selftest   jump to the grid optimum, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _232_Laya_CouponDesign_LCL_Frm;

begin
  Application.Title := 'Coupon face and threshold design (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaCouponForm, LayaCouponForm);
  Application.Run;
end.
