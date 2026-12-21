program _286_Laya_Beeswarm_LCL;

{$mode objfpc}{$H+}

// An average of 5.1 minutes hides two populations: 77% resolved under three
// minutes and 8% queued for over half an hour. A beeswarm shows distribution
// shape and individual position at once, which no single number can do.

uses
  Interfaces, Forms,
  _286_Laya_Beeswarm_LCL_Frm;

begin
  Application.Title := 'Laya Beeswarm (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaBeeswarmForm, LayaBeeswarmForm);
  Application.Run;
end.
