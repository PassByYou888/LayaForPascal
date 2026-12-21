program _275_Laya_SupplyNet;
// ============================================================================
//  _275_Laya_SupplyNet - 供应商断链最小割
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  SupplyNet in 'SupplyNet.pas' {TLayaSupplyNetForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSupplyNetForm, LayaSupplyNetForm);
  Application.Run;
end.
