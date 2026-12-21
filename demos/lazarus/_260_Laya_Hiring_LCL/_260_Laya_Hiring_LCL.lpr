program _260_Laya_Hiring_LCL;

{$mode objfpc}{$H+}

// Three hiring funnels side by side: 12000 impressions against 300 referrals, with
// the cost per hire of each mix judged against the 4000 CNY and 3 hire rule.

uses
  Interfaces, Forms,
  _260_Laya_Hiring_LCL_Frm;

begin
  Application.Title := 'Laya Hiring (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaHiringForm, LayaHiringForm);
  Application.Run;
end.
