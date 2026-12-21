program _183_Laya_Sentiment_VCL;
// ============================================================================
//  _183_Laya_Sentiment_VCL - sentiment / escalation view with laya engine.
//
//  VCL desktop view of the service described in X:\laya. Everything the window
//  needs lives next to the exe:
//      _183_Laya_Sentiment_VCL_service.json   python + library root (editable)
//      _183_Laya_Sentiment_VCL_input.txt     message text used on start-up
//      _183_Laya_Sentiment_VCL_run.log       what happened, one line per event
//      _183_Laya_Sentiment_VCL_screen.png    screenshot written on close
//
//  Command line:
//      -selftest        run the built-in sequence, screenshot, then close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Sentiment_VCL_Frm in 'Laya_Sentiment_VCL_Frm.pas' {LayaSentimentForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSentimentForm, LayaSentimentForm);
  Application.Run;
end.
