unit LetsAssistHttpIntf;

{$mode objfpc}{$H+}

interface

{ One request, with headers and a body, for the things that are not the
  rendezvous.

  The rendezvous needed a POST with nothing in it, and got one. Talking to
  NetBird's API needs a method, an authorization header and a JSON body, and
  it should not need a second HTTP stack to get them: on Windows the same
  WinHTTP session serves both, with the system's certificate store and the
  proxy the machine was configured with.

  Deliberately small. Everything above it - which endpoints exist, what the
  answers mean - belongs to whoever is talking, not to the wire. }

type
  IHttpClient = interface
    ['{4A2F7B93-2E4D-4C1E-9A67-8B0D5F2C41A3}']
    { AHeaders is what goes on the wire, one per line, separated by CRLF and
      without a trailing one: 'Authorization: Token abc'#13#10'Accept:
      application/json'. Returns the HTTP status, or zero when the request
      could not be made at all - which is a different thing from a refusal and
      is treated differently by every caller. }
    function Send(const AMethod, AUrl, AHeaders: string;
      const ABody: UTF8String; out AResponse: UTF8String): Integer;
    function LastError: string;
  end;

implementation

end.
