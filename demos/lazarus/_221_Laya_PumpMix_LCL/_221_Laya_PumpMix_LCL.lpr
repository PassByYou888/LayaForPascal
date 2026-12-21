program _221_Laya_PumpMix_LCL;
// ============================================================================
//  Pump station - Lazarus/LCL port of _221_Laya_PumpMix. Six parallel pump
//  H-Q curves, the combined curve and the pipeline characteristic on one chart;
//  clicking a pump card moves the duty point and the shaft power.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _221_Laya_PumpMix_LCL_Frm;

begin
  Application.Title := 'Pump station - which pumps cost the least power (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaPumpForm, LayaPumpForm);
  Application.Run;
end.
