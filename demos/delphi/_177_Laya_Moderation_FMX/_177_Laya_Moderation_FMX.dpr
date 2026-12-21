program _177_Laya_Moderation_FMX;
// ============================================================================
//  _177_Laya_Moderation_FMX - post moderation console (FireMonkey).
//
//  Same service, different question preset and a different widget set: laya is
//  asked with the "moderation" preset (toxic / harassment / threat / spam plus
//  a severity score). The point of this demo is that the answer rendering code
//  is shared with the VCL demo through Laya.Draw, while the window itself is
//  FMX.
//
//  Files next to the exe:
//      _177_Laya_Moderation_FMX_service.json   launcher settings
//      _177_Laya_Moderation_FMX_input.txt      post text used at start-up
//      _177_Laya_Moderation_FMX_run.log        trace
//      _177_Laya_Moderation_FMX_screen.png     screenshot on close
//
//  Command line: -selftest runs the built-in sequence and closes.
// ============================================================================
{$R *.res}

uses
  System.StartUpCopy,
  FMX.Forms,
  Laya_Moderation_FMX_Frm in 'Laya_Moderation_FMX_Frm.pas' {LayaModerationForm};

begin
  Application.Initialize;
  Application.CreateForm(TLayaModerationForm, LayaModerationForm);
  Application.Run;
end.
