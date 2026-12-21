program _299_Laya_Calendar;
// ============================================================================
//  _299_Laya_Calendar - 能耗月报看不出周日凌晨在漏气
//  Command line: -selftest
// ============================================================================
{$APPTYPE GUI}
{$R *.res}

uses
  Vcl.Forms,
  CalendarHeat in 'CalendarHeat.pas' {TLayaCalendarHeatForm};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TLayaCalendarHeatForm, LayaCalendarHeatForm);
  Application.Run;
end.
