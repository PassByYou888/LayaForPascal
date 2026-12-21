program _219_Laya_ColdDock;
// ============================================================================
//  _219_Laya_ColdDock - 冷库月台 · 八车货怎么排才不压车
//
//  Four docks, one cold store: frozen, chilled, ambient, plus one swing dock
//  that needs half an hour of pre-cool between temperature bands. Eight trucks
//  arrive with a temperature band, a service time and a priority. The plan is a
//  Gantt board - drag a truck up/down to another dock or left/right in time and
//  the board tells you at once whether that dock can take that band, whether the
//  slot is free, and how long the driver waits.
//
//  Command line: -selftest  auto-plan, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_ColdDock_Frm in 'Laya_ColdDock_Frm.pas' {LayaColdDockForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaColdDockForm, LayaColdDockForm);
  Application.Run;
end.
