program LetsAssist;

{$mode objfpc}{$H+}

uses
  Interfaces,
  Forms,
  MainForm;

{$R *.res}

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.CreateForm(TLetsAssistMainForm, LetsAssistMainForm);
  Application.Run;
end.
