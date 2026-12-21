program _283_Laya_Bullet_LCL;

{$mode objfpc}{$H+}

// Twelve stores looked below target, and management scolded everybody. The lie
// was in the denominator: headquarters support hours counted as the store's own.
// A bullet chart shows per store how far off the value sits and in which band.

uses
  Interfaces, Forms,
  _283_Laya_Bullet_LCL_Frm;

begin
  Application.Title := 'Laya Bullet (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaBulletForm, LayaBulletForm);
  Application.Run;
end.
