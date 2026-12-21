program _188_Laya_PersonaKappa_VCL;
// ============================================================================
//  _188_Laya_PersonaKappa_VCL - does laya route the same ticket the same way
//  when the instruction changes?
//
//  Three instruction sets (first line agent, on call engineer, quality manager)
//  ask the SAME 3 option question about the SAME tickets. That turns one model
//  into three "raters", which is exactly the setup Fleiss' kappa was invented
//  for, and it answers a question accuracy cannot: is the label a property of
//  the ticket, or of the prompt we happened to write?
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Every file it touches lives next to the exe:
//
//      _188_Laya_PersonaKappa_VCL_service.json   endpoint settings (editable)
//      _188_Laya_PersonaKappa_VCL_data.csv       kind|text set (billing/bug/howto)
//      _188_Laya_PersonaKappa_VCL_run.log        event log
//      _188_Laya_PersonaKappa_VCL_stats.csv      kappa summary + per ticket choices
//      _188_Laya_PersonaKappa_VCL_screen.png     screenshot written on close
//
//  Command line:
//      -selftest    attach, evaluate, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_PersonaKappa_Frm in 'Laya_PersonaKappa_Frm.pas' {LayaKappaForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaKappaForm, LayaKappaForm);
  Application.Run;
end.
