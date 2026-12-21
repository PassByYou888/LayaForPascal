program _261_Laya_Bun_LCL;

{$mode objfpc}{$H+}

// An X-bar control chart over 30 trays and a 150-bun histogram: the first chart
// says when the process moved, the second says how many buns are out of spec now.

uses
  Interfaces, Forms,
  _261_Laya_Bun_LCL_Frm;

begin
  Application.Title := 'Laya Bun (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaBunForm, LayaBunForm);
  Application.Run;
end.
