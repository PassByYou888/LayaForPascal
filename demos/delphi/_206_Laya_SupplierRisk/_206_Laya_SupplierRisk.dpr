program _206_Laya_SupplierRisk;
// ============================================================================
//  _206_Laya_SupplierRisk - 供应商风险矩阵 · 钱花在哪、风险压在哪
//
//  一种新的交互：不是表，是一个平面。点气泡看供应商，四间屋子自动分级；
//  模型读指标给处置候选，本机按象限与单源与否定论。
//
//  Files next to the exe:
//      _206_Laya_SupplierRisk_service.json
//      _206_Laya_SupplierRisk_data.csv  supplier|category|spend_k|risk|critical|single
//      _206_Laya_SupplierRisk_run.log
//      _206_Laya_SupplierRisk_stats.csv
//      _206_Laya_SupplierRisk_screen.png
//
//  Command line: -selftest  pick top supplier, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_SupplierRisk_Frm in 'Laya_SupplierRisk_Frm.pas' {LayaSupForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSupForm, LayaSupForm);
  Application.Run;
end.
