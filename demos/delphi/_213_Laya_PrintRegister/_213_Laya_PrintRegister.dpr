program _213_Laya_PrintRegister;
// ============================================================================
//  _213_Laya_PrintRegister - 工序流转 · 卡在哪一道
//
//  WIP per station is easy to count and easy to misread. This window puts the
//  process graph on screen: line width is flow, bubble size is PageRank, the
//  badge is WIP. Click a station and the upstream chain turns red, the
//  downstream chain orange - the shop floor argument ("it is not us, it is the
//  feeder") becomes visible. Engine: Z.Learn.PageRank (X:\Learn).
//
//  Command line: -selftest  select the worst station, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_PrintRegister_Frm in 'Laya_PrintRegister_Frm.pas' {LayaPrintForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaPrintForm, LayaPrintForm);
  Application.Run;
end.