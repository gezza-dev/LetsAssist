unit MacFileCredential;
{$mode objfpc}{$H+}
interface
uses LetsAssistPemCredential;
type
  TMacFileCredential = class(TPemFileCredential)
    function Describe: string; override;
  end;
implementation
function TMacFileCredential.Describe: string;
begin Result := 'macOS PEM TLS identity'; end;
end.
