program _178_Laya_Batch_VCL;
// ============================================================================
//  _178_Laya_Batch_VCL - triage a queue of support tickets with laya.
//
//  Where 176 answers one ticket, this one sends the whole queue in a single
//  laya.batch call and writes the verdicts back to a CSV. Everything it needs
//  sits next to the exe:
//      _178_Laya_Batch_VCL_input.csv      id,message  (written on first run)
//      _178_Laya_Batch_VCL_output.csv     verdicts, rewritten on every run
//      _178_Laya_Batch_VCL_service.json   python + library root (editable)
//      _178_Laya_Batch_VCL_run.log        what happened, one line per event
//      _178_Laya_Batch_VCL_screen.png     screenshot written by -selftest
//
//  Command line:
//      -selftest        run the built-in sequence, screenshot, then close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Batch_VCL_Frm in 'Laya_Batch_VCL_Frm.pas' {LayaBatchForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaBatchForm, LayaBatchForm);
  Application.Run;
end.
