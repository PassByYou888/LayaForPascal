program _288_Laya_ValueStream_LCL;

{$mode objfpc}{$H+}

// Twenty three point seven days of lead time against four point two hours of
// machining: a value stream map splits waiting from working, so the money goes
// to the queues instead of to faster machines.

uses
  Interfaces, Forms,
  _288_Laya_ValueStream_LCL_Frm;

begin
  Application.Title := 'Laya ValueStream (LCL)';
  Application.Initialize;
  Application.CreateForm(TLayaValueStreamForm, LayaValueStreamForm);
  Application.Run;
end.
