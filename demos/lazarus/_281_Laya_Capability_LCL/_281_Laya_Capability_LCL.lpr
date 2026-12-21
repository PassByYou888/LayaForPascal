program _281_Laya_Capability_LCL;

{$mode objfpc}{$H+}

// Process capability on a histogram: every bag passes the specification, yet the
// mean hugs the upper limit, so the line gives away four million CNY a year. Cp
// measures the width, Cpk measures the offset off centre.

uses
  Interfaces, Forms,
  _281_Laya_Capability_LCL_Frm;

begin
  Application.Title := 'Laya Capability (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaCapabilityForm, LayaCapabilityForm);
  Application.Run;
end.
