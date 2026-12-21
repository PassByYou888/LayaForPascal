program _278_Laya_Fishbone;
// ============================================================================
//  _278_Laya_Fishbone - 一批电机不良率翻四倍，鱼骨图给你定到枪上（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Fishbone in 'Fishbone.pas' {TLayaFishboneForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaFishboneForm, LayaFishboneForm);
  Application.Run;
end.
