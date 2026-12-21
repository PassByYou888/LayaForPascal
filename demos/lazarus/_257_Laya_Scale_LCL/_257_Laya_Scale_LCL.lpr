program _257_Laya_Scale_LCL;

{$mode objfpc}{$H+}

// Ten suppliers, twelve weighings each: box plots show who is short and who is
// merely erratic, and three bars show what each fix still loses in a year.

uses
  Interfaces, Forms,
  _257_Laya_Scale_LCL_Frm;

begin
  Application.Title := 'Laya Scale (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaScaleForm, LayaScaleForm);
  Application.Run;
end.
