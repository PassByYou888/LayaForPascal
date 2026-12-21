program _225_Laya_Fouling_LCL;
// ============================================================================
//  Heat exchanger fouling - Lazarus/LCL port. Four thermometers plus flow are
//  inverted into a fouling resistance, the asymptotic curve is fitted and the
//  cleaning day is extrapolated; the "today" cursor is drag-able.
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _225_Laya_Fouling_LCL_Frm;

begin
  Application.Title := 'Heat exchanger fouling - cleaning day from four thermometers (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaFoulingForm, LayaFoulingForm);
  Application.Run;
end.
