program _204_Laya_PickRoute;
// ============================================================================
//  _204_Laya_PickRoute - 仓库拣货路线 · 三种走法同一张单
//
//  一种新的交互：一张拣货单，三条路线画在同一层楼上，点按钮就换路线，
//  小车会真的跑一遍。模型读三条里程给候选，本机按最短定论。
//
//  Files next to the exe:
//      _204_Laya_PickRoute_service.json
//      _204_Laya_PickRoute_data.csv   order|seq|sku|aisle|bay
//      _204_Laya_PickRoute_run.log
//      _204_Laya_PickRoute_stats.csv
//      _204_Laya_PickRoute_screen.png
//
//  Command line: -selftest  pick best route, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_PickRoute_Frm in 'Laya_PickRoute_Frm.pas' {LayaPickForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaPickForm, LayaPickForm);
  Application.Run;
end.
