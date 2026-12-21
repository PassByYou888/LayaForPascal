program _220_Laya_Sterilizer;
// ============================================================================
//  _220_Laya_Sterilizer - 消毒供应中心 · 一锅能装几个包
//
//  Chamber 600 by 420 mm, nine instrument packs of different sizes, three
//  needed for the afternoon list. Packs are dragged in and out of the chamber;
//  overlap or overhang is refused on drop, and the board keeps score of area
//  fill and of which urgent packs made it into the same cycle.
//
//  Command line: -selftest  auto-load, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_Sterilizer_Frm in 'Laya_Sterilizer_Frm.pas' {LayaSterilizerForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaSterilizerForm, LayaSterilizerForm);
  Application.Run;
end.
