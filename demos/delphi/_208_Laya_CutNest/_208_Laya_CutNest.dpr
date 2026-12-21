program _208_Laya_CutNest;
// ============================================================================
//  _208_Laya_CutNest - 裁床套裁 · 两种排法在同一卷布上
//
//  The nesting engine is Z.Industry.CutNest (X:\Learn). This window is only
//  the part a cutting-room manager needs: both layouts drawn on the roll,
//  the waste priced at 28 CNY/m2 plus 45 CNY per spread, and laya naming one.
//
//  Files next to the exe:
//      _208_Laya_CutNest_service.json
//      _208_Laya_CutNest_run.log
//      _208_Laya_CutNest_stats.csv
//      _208_Laya_CutNest_screen.png
//
//  Command line: -selftest  pick the cheaper plan, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_CutNest_Frm in 'Laya_CutNest_Frm.pas' {LayaCutForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCutForm, LayaCutForm);
  Application.Run;
end.
