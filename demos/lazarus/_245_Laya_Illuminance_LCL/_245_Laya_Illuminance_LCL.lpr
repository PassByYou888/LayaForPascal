program _245_Laya_Illuminance_LCL;
// ============================================================================
//  Shop-floor illuminance field: point-source high-bay lamps over a 24 x 16 m
//  floor, contoured at 100..500 lx with the 300 lx pass line drawn white.
//  Drag a lamp and the whole field is re-evaluated; three presets and an
//  automatic grid search show what moving or adding lamps does.
//
//  Command line: -selftest     log the three presets, snapshot, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _245_Laya_Illuminance_LCL_Frm;

begin
  Application.Title := 'Shop-floor illuminance (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaIlluminanceForm, LayaIlluminanceForm);
  Application.Run;
end.
