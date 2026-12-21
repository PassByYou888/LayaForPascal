program _276_Laya_StoreSlope;
// ============================================================================
//  _276_Laya_StoreSlope - 门店排名两期漂移
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  StoreSlope in 'StoreSlope.pas' {TLayaStoreSlopeForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaStoreSlopeForm, LayaStoreSlopeForm);
  Application.Run;
end.
