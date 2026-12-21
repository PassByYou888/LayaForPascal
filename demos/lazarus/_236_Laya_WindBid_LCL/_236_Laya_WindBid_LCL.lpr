program _236_Laya_WindBid_LCL;
// ============================================================================
//  Wind farm output bidding: which quantile to declare under an asymmetric
//  deviation penalty. Scans 50 quantiles over 7 days x 96 points and draws the
//  U-shaped cost curve next to one day of forecast / actual / bid.
//
//  Command line: -selftest   log both presets, snapshot at the 95% bid, exit
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _236_Laya_WindBid_LCL_Frm;

begin
  Application.Title := 'Wind output bidding (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaWindForm, LayaWindForm);
  Application.Run;
end.
