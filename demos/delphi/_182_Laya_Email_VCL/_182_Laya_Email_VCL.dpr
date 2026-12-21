program _182_Laya_Email_VCL;
// ============================================================================
//  _182_Laya_Email_VCL - inbound email triage with the laya decision engine.
//
//  VCL desktop view of the service described in X:\laya. Everything the window
//  needs lives next to the exe:
//      _182_Laya_Email_VCL_service.json   python + library root (editable)
//      _182_Laya_Email_VCL_input.txt     email body used on start-up
//      _182_Laya_Email_VCL_run.log       what happened, one line per event
//      _182_Laya_Email_VCL_screen.png    screenshot written on close
//
//  Command line:
//      -selftest        run the built-in sequence, screenshot, then close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Email_VCL_Frm in 'Laya_Email_VCL_Frm.pas' {LayaEmailForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaEmailForm, LayaEmailForm);
  Application.Run;
end.
