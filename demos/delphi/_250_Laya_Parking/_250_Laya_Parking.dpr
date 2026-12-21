program _250_Laya_Parking;
// ============================================================================
//  _250_Laya_Parking - 停车 · 晚上回来停哪
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Parking_Frm in 'Laya_Parking_Frm.pas' {TLayaParkingForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaParkingForm, LayaParkingForm);
  Application.Run;
end.
