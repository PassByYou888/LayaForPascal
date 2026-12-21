program _227_Laya_PipeRoute;
// ============================================================================
//  _227_Laya_PipeRoute - Plant room pipe routing with bend penalty.
//  Drag obstacles and endpoints; Dijkstra over (cell, heading) states.
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_PipeRoute_Frm in 'Laya_PipeRoute_Frm.pas' {LayaPipeForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaPipeForm, LayaPipeForm);
  Application.Run;
end.
