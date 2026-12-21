program _207_Laya_MarginBridge;
// ============================================================================
//  _207_Laya_MarginBridge - 毛利率桥 · 归因树
//
//  Click a node in the tree, the bridge dims the rest and says what that node
//  costs. laya names a culprit, the local rule ranks by points.
//
//  Files next to the exe:
//      _207_Laya_MarginBridge_service.json
//      _207_Laya_MarginBridge_data.csv  id|parent|level|name|delta|note
//      _207_Laya_MarginBridge_run.log
//      _207_Laya_MarginBridge_stats.csv
//      _207_Laya_MarginBridge_screen.png
//
//  Command line: -selftest  select the biggest drag, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_MarginBridge_Frm in 'Laya_MarginBridge_Frm.pas' {LayaMarginForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaMarginForm, LayaMarginForm);
  Application.Run;
end.
