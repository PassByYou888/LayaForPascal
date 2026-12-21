program _272_Laya_UsedCar;
// ============================================================================
//  _272_Laya_UsedCar - 二手车收车定价，凭感觉收进来就砸手里
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  UsedCar in 'UsedCar.pas' {TLayaUsedCarForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaUsedCarForm, LayaUsedCarForm);
  Application.Run;
end.
