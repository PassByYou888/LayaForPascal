program _203_Laya_ColdChainWall;
// ============================================================================
//  _203_Laya_ColdChainWall - 冷链温度巡监墙 · 24 探头 × 96 小时
//
//  一种新的交互：不点"运行"，而是一面墙。24 个探头 × 96 个小时的色块，
//  一眼看出哪一排、哪一段出了事；点哪一行，下面就展开那一根的曲线。
//  模型读报警摘要，给处置优先级候选；本机按温度与持续时间定论。
//
//  Files next to the exe:
//      _203_Laya_ColdChainWall_service.json
//      _203_Laya_ColdChainWall_data.csv   probe|zone|hour|temp
//      _203_Laya_ColdChainWall_run.log
//      _203_Laya_ColdChainWall_stats.csv
//      _203_Laya_ColdChainWall_screen.png
//
//  Command line: -selftest  scan, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ColdChain_Frm in 'Laya_ColdChain_Frm.pas' {LayaColdForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaColdForm, LayaColdForm);
  Application.Run;
end.
