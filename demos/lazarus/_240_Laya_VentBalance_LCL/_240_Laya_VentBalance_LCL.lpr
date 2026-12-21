program _240_Laya_VentBalance_LCL;
// ============================================================================
//  Mine ventilation split: node pressure method over a two-district network with
//  one damper, swept across 21 resistance multipliers, with the multiplier that
//  reaches the prescribed 58 : 42 split interpolated from the sweep.
//
//  Command line: -selftest             log free / balanced / free, snapshot, exit
//                -selftest -attach      same, but ask a live laya service first
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _240_Laya_VentBalance_LCL_Frm;

begin
  Application.Title := 'Ventilation split by damper (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaVentForm, LayaVentForm);
  Application.Run;
end.
