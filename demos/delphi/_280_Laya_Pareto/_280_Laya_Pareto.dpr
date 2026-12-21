program _280_Laya_Pareto;
// ============================================================================
//  _280_Laya_Pareto - 售后什么故障都备货，钱全压在死库存上（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Pareto in 'Pareto.pas' {TLayaParetoForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaParetoForm, LayaParetoForm);
  Application.Run;
end.
