program _296_Laya_TreeMap;
// ============================================================================
//  _296_Laya_TreeMap - 钱最多的那堆货，可能是最该清掉的（VCL）
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  TreeMap in 'TreeMap.pas' {TLayaTreeMapForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaTreeMapForm, LayaTreeMapForm);
  Application.Run;
end.
