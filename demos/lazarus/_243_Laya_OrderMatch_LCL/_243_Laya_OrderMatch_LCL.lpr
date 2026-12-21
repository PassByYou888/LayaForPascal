program _243_Laya_OrderMatch_LCL;
// ============================================================================
//  Limit order book matching under three rules (price-only, price+time,
//  price+time with self-trade prevention) on the same 16 orders, so volume,
//  VWAP and self-trade counts can be compared before a venue picks a rule.
//
//  Command line: -selftest             log all three rules, snapshot, exit
//                -selftest -attach      same, but ask a live laya service first
// ============================================================================
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this pulls in the LCL widgetset
  Forms,
  _243_Laya_OrderMatch_LCL_Frm;

begin
  Application.Title := 'Limit order matching (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaMatchForm, LayaMatchForm);
  Application.Run;
end.