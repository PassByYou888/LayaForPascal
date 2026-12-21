program _298_Laya_Waterfall;
// ============================================================================
//  _298_Laya_Waterfall - 成本超了两百万，却说不清是谁超的
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Waterfall in 'Waterfall.pas' {TLayaWaterfallForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaWaterfallForm, LayaWaterfallForm);
  Application.Run;
end.
