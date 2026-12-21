program _259_Laya_Charger;
// ============================================================================
//  _259_Laya_Charger - 小区 24 个充电口，晚上不够用
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Charger_Frm in 'Laya_Charger_Frm.pas' {TLayaChargerForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaChargerForm, LayaChargerForm);
  Application.Run;
end.
