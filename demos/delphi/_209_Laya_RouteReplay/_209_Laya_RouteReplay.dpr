program _209_Laya_RouteReplay;
// ============================================================================
//  _209_Laya_RouteReplay - 末端配送 · 一条路线是怎么被改短的
//
//  The planner accepts a 27-stop district route because it "looks fine". This
//  window replays how the route actually got 30% shorter: nearest neighbour
//  builds the first lap, then 2-opt swaps two edges per pass. Every pass is a
//  frame you can scrub, so the improvement stops being a black box.
//  Engine: Z.Learn.TSP (X:\Learn). No data csv - the stops ship in the unit.
//
//  Command line: -selftest  run to the last frame, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_RouteReplay_Frm in 'Laya_RouteReplay_Frm.pas' {LayaRouteForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRouteForm, LayaRouteForm);
  Application.Run;
end.