program _217_Laya_RelayCoord;
// ============================================================================
//  _217_Laya_RelayCoord - 继电保护定值 · 越级跳闸从哪来
//
//  Three overcurrent relays in series on a 10 kV feeder. If the time grading
//  is off, the transformer breaker trips before the customer's own breaker:
//  one line fault blacks out a whole busbar. IEC 60255 curves are drawn on
//  log-log axes, the sweep finds the worst discrimination margin, and the
//  operator can re-tune until the margin clears 0.30 s.
//
//  Command line: -selftest  fix a fault current, sweep, capture, close
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  Laya_RelayCoord_Frm in 'Laya_RelayCoord_Frm.pas' {LayaRelayForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaRelayForm, LayaRelayForm);
  Application.Run;
end.