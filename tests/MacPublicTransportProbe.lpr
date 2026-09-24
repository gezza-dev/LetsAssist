program MacPublicTransportProbe;
{$mode objfpc}{$H+}
uses cthreads, SysUtils, fpjson, jsonparser, MacHttpTransport, LetsAssistRendezvousIntf, LetsAssistHttpIntf;
var T:IRendezvousTransport;S:IRendezvousSocket;H:IHttpClient;Reply:UTF8String;
    J:TJSONData;Deadline:QWord;Ready:Boolean;Kind:string;
begin
  try
    T:=TMacHttpTransport.Create(ParamStr(1));
    if ParamStr(2)='ntfy' then begin
      Supports(T,IHttpClient,H);
      if H.Send('GET','https://ntfy.sh/v1/health','','',Reply)<>200 then
        raise Exception.Create('ntfy HTTPS health failed: '+T.LastError);
      S:=T.OpenSocket('https://ntfy.sh/letsassist-transport-probe-'+IntToHex(GetTickCount64,16)+'/ws');
      if S=nil then raise Exception.Create('ntfy WSS failed: '+T.LastError);
      if S.ReceiveText(15000,Reply)<>rrMessage then raise Exception.Create('ntfy open event missing');
      J:=GetJSON(Reply);try Ready:=(J is TJSONObject) and (TJSONObject(J).Get('event','')='open');finally J.Free;end;
      if not Ready then raise Exception.Create('Unexpected ntfy event');
      WriteLn('PASS: ntfy HTTPS health and WSS open event (no publication)');
    end else begin
      S:=T.OpenSocket(ParamStr(2));
      if S=nil then raise Exception.Create('Nostr WSS failed: '+T.LastError);
      // Empty historical subscription: no signing key, identity or publication.
      S.SendText('["REQ","letsassist-transport-probe",{"kinds":[29382],"limit":0}]');
      Ready:=False;Deadline:=GetTickCount64+15000;
      while not Ready and (GetTickCount64<Deadline) do begin
        case S.ReceiveText(500,Reply) of
          rrClosed:raise Exception.Create('Nostr closed: '+S.LastError);
          rrMessage:begin
            J:=GetJSON(Reply);
            try
              if (J is TJSONArray) and (J.Count>=2) then begin
                Kind:=J.Items[0].AsString;
                Ready:=(Kind='EOSE') and (J.Items[1].AsString='letsassist-transport-probe');
                if Kind='CLOSED' then raise Exception.Create('Relay refused subscription');
              end;
            finally J.Free;end;
          end;
        end;
      end;
      if not Ready then raise Exception.Create('Nostr EOSE timed out');
      S.SendText('["CLOSE","letsassist-transport-probe"]');
      WriteLn('PASS: Nostr WSS subscription acknowledged (no publication)');
    end;
    S.Close;S:=nil;H:=nil;T:=nil;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
