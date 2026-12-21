program _185_Laya_Confusion_VCL;
// ============================================================================
//  _185_Laya_Confusion_VCL - confusion matrix view for the laya engine.
//
//  Start laya first (laya.cmd or python laya.py in its own directory), then run
//  this exe. Everything the window needs lives next to the exe:
//
//      _185_Laya_Confusion_VCL_service.json   endpoint settings (editable)
//      _185_Laya_Confusion_VCL_data.csv       gold|text evaluation set
//      _185_Laya_Confusion_VCL_run.log        event log
//      _185_Laya_Confusion_VCL_stats.csv      matrix + per class metrics
//      _185_Laya_Confusion_VCL_screen.png     screenshot written on close
//
//  Command line:
//      -selftest    attach, evaluate, screenshot, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Confusion_VCL_Frm in 'Laya_Confusion_VCL_Frm.pas' {LayaConfusionForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaConfusionForm, LayaConfusionForm);
  Application.Run;
end.
