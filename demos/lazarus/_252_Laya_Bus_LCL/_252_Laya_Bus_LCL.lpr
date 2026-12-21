program _252_Laya_Bus_LCL;

{$mode objfpc}{$H+}

// Bus working timetable: three crewing plans against the 10-minute wait and the
// 100 percent load factor, with the peak section called out on the chart.

uses
  Interfaces, Forms,
  _252_Laya_Bus_LCL_Frm;

begin
  Application.Title := 'Laya Bus (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaBusForm, LayaBusForm);
  Application.Run;
end.
