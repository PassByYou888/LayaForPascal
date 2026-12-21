program _266_Laya_Return_LCL;

{$mode objfpc}{$H+}

// A two-ring sunburst of return reasons and their concrete causes, so the widest
// slice (size, not quality) gets the money first.

uses
  Interfaces, Forms,
  _266_Laya_Return_LCL_Frm;

begin
  Application.Title := 'Laya Return (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaReturnForm, LayaReturnForm);
  Application.Run;
end.
