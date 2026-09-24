unit MacNetBirdForm;
{$mode objfpc}{$H+}
interface
uses Classes,Forms,MacNetBirdFrame;
type
  TMacNetBirdForm=class(TForm)
    NetworkSettings:TMacNetBirdFrame;
    procedure FormCreate(Sender:TObject);
  end;
implementation
{$R *.lfm}
procedure TMacNetBirdForm.FormCreate(Sender:TObject);
begin NetworkSettings.OpenEditor;end;
end.
