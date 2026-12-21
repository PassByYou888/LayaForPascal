program _176_Laya_Triage_VCL;
// ============================================================================
//  _176_Laya_Triage_VCL - support ticket triage with the laya decision engine.
//
//  VCL desktop view of the service described in X:\laya. Everything the window
//  needs lives next to the exe:
//      _176_Laya_Triage_VCL_service.json   python + library root (editable)
//      _176_Laya_Triage_VCL_input.txt      ticket text used on start-up
//      _176_Laya_Triage_VCL_run.log        what happened, one line per event
//      _176_Laya_Triage_VCL_screen.png     screenshot written on close
//
//  Command line:
//      -selftest        run the built-in sequence, screenshot, then close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Triage_VCL_Frm in 'Laya_Triage_VCL_Frm.pas' {LayaTriageForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaTriageForm, LayaTriageForm);
  Application.Run;
end.
