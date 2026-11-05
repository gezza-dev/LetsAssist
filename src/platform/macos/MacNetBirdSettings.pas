unit MacNetBirdSettings;
{$mode objfpc}{$H+}
interface
uses LetsAssistNativeNetBirdSettings;
type
  TMacNetBirdCredential = TNativeNetBirdCredential;
  TMacNetBirdConfig = TNativeNetBirdConfig;
  TMacNetBirdSettings = TNativeNetBirdSettings;
const mcToken = nckToken; mcSetupKey = nckSetupKey;
procedure ValidateMacNetBirdConfig(const Config:TMacNetBirdConfig);
procedure ClearMacSecret(var S:string);overload;
procedure ClearMacSecret(var S:UTF8String);overload;
function EncodeMacNetBirdConfig(const Config:TMacNetBirdConfig):UTF8String;
function DecodeMacNetBirdConfig(const Value:UTF8String):TMacNetBirdConfig;
implementation
procedure ValidateMacNetBirdConfig(const Config:TMacNetBirdConfig);
begin ValidateNativeNetBirdConfig(Config); end;
procedure ClearMacSecret(var S:string);overload;
begin ClearNativeSecret(S); end;
procedure ClearMacSecret(var S:UTF8String);overload;
begin ClearNativeSecret(S); end;
function EncodeMacNetBirdConfig(const Config:TMacNetBirdConfig):UTF8String;
begin Result:=EncodeNativeNetBirdConfig(Config); end;
function DecodeMacNetBirdConfig(const Value:UTF8String):TMacNetBirdConfig;
begin Result:=DecodeNativeNetBirdConfig(Value); end;
end.
