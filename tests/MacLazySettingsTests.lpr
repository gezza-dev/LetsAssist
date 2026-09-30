program MacLazySettingsTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, CocoaAll, Forms, Controls, Classes, SysUtils,
  MacMainForm,SettingsPanel,WindowsNetBirdSettings,LetsAssistProxyCredentials,
  LetsAssistProxySettings,LetsAssistSettingsStore;
type TTestForm=class(TLetsAssistMacForm)
 protected procedure DoCreate;override;
end;
procedure TTestForm.DoCreate;begin end;
var NetReads,ProxyReads:Integer;Deny:Boolean;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S);end;
function ReadNet(out S:TNetBirdSettings):Boolean;
begin
 Inc(NetReads);if Deny then raise Exception.Create('fixture access denied');
 S:=Default(TNetBirdSettings);S.PersonalAccessToken:='fixture-token';Result:=True;
end;
function ReadProxy(const S:string):string;
begin Inc(ProxyReads);if Deny then raise Exception.Create('fixture access denied');Result:='fixture-password';end;
var F:TTestForm;P:TLetsAssistSettingsPanel;Dir,Path:string;L:TStringList;G:TGUID;S:TProxySettings;
procedure WaitForDetection;
var Deadline:QWord;
begin
 Deadline:=GetTickCount64+1500;
 while GetTickCount64<Deadline do begin Application.ProcessMessages;Sleep(10);end;
end;
begin
 try
 Application.Initialize;NSApplication.sharedApplication.finishLaunching;
 CreateGUID(G);Dir:=GetTempDir+'LetsAssistLazySettings-'+GUIDToString(G);ForceDirectories(Dir);
 SettingsDirectoryTestOverride:=Dir;EnableUnifiedSettings(Dir);Path:=Dir+'/proxy-v1.txt';
 NetBirdLoadTestHook:=@ReadNet;ProxyUnprotectTestHook:=@ReadProxy;
 SystemProxyDetectionTestEnabled:=True;SystemProxyDetectionTestURL:='';
 L:=TStringList.Create;
 try
  L.Add('direct');L.Add('proxy.invalid');L.Add('443');L.Add('1');L.Add('fixture-user');L.Add('fixture-ciphertext');L.Add('https');L.Add('1');
  L.Add('http://system.invalid:3128');L.Add('system-user');L.Add('system-ciphertext');
  L.Add('{"https":{"host":"proxy.invalid","port":"443","username":"fixture-user","passwordProtected":"fixture-ciphertext"},"http":{"host":"other.invalid","port":"3128","username":"other-user","passwordProtected":"other-ciphertext"}}');
  WriteSettings(Path,L);
 finally L.Free;end;
 F:=TTestForm.Create(nil);P:=nil;
 try
  P:=TLetsAssistSettingsPanel.CreateBound(F,F.SettingsPanel);
  Check((NetReads=0) and (ProxyReads=0),'Construction read credentials');
  P.ShowPage(spGeneral);P.ShowPage(spNostrRelays);P.ShowPage(spDiagnostics);P.ShowPage(spPermissions);
  Check((NetReads=0) and (ProxyReads=0),'Unrelated settings read credentials');
  InitializeProxySettings(Path);Check(ProxyReads=0,'Direct initialization decrypted password');
  P.ShowPage(spProxy);Check(ProxyReads=0,'Direct proxy page decrypted inactive profile');
  F.SaveProxyButton.Click;S:=LoadProxySettings(Path);
  Check((S.PasswordProtected='fixture-ciphertext') and (S.SystemPasswordProtected='system-ciphertext'),'Direct save lost stored secrets');
  Check(ProxyReads=0,'Direct save read secrets');
  S.Mode:=pmManual;SaveProxySettings(Path,S,True,True);InitializeProxySettings(Path);
  Check(ProxyReads=0,'Manual startup configuration read secrets');
  S.Mode:=pmDirect;SaveProxySettings(Path,S,True,True);InitializeProxySettings(Path);
  F.ProxyManual.Checked:=True;
  Check(ProxyReads=1,'Manual selected profile must load once');
  Check(F.ProxyPassword.Text='fixture-password','Manual password not shown');
  P.ShowPage(spGeneral);P.ShowPage(spProxy);Check(ProxyReads=1,'Proxy revisit repeated read');
  F.ProxyType.ItemIndex:=0;F.ProxyType.OnChange(F.ProxyType);
  Check(ProxyReads=2,'Switching profile must load only the selected one');
  SystemProxyDetectionTestURL:='http://different.invalid:3128';
  F.ProxySystem.Checked:=True;WaitForDetection;
  Check(ProxyReads=2,'Different system proxy accessed saved credential');
  P.ShowPage(spGeneral);SystemProxyDetectionTestURL:='http://system.invalid:3128';
  P.ShowPage(spProxy);WaitForDetection;
  Check(ProxyReads=3,'Matching system proxy did not load its credential once');
  P.ShowPage(spNetwork);Check(NetReads=1,'Network must load on first visit');
  P.ShowPage(spDiagnostics);P.ShowPage(spNetwork);Check(NetReads=1,'Network revisit repeated read');
  Check(P.CurrentSettings.PersonalAccessToken='fixture-token','Network draft lost');
 finally P.Free;F.Free;end;
 Deny:=True;NetReads:=0;ProxyReads:=0;
 F:=TTestForm.Create(nil);P:=nil;
 try
  P:=TLetsAssistSettingsPanel.CreateBound(F,F.SettingsPanel);
  P.ShowPage(spNetwork);Check(NetReads=1,'Denied page read count: '+IntToStr(NetReads));
  Check(not F.SaveNetworkButton.Enabled,'Denied read may overwrite a stored credential');
  P.ShowPage(spGeneral);P.ShowPage(spDiagnostics);Check(NetReads=1,'Denied credential retried on unrelated page');
  P.ShowPage(spNetwork);Check(NetReads=2,'Explicit revisit must allow retry');
  P.ShowPage(spProxy);F.ProxyManual.Checked:=True;
  Check((ProxyReads=1) and not F.SaveProxyButton.Enabled,'Denied proxy read not gated');
  F.ProxyDirect.Checked:=True;F.SaveProxyButton.Click;
  S:=LoadProxySettings(Path);Check(S.PasswordProtected='fixture-ciphertext','Denied read destroyed inactive password');
 finally P.Free;F.Free;end;
 DeleteFile(Dir+'/settings.json');RemoveDir(Dir);
 WriteLn('PASS shared Settings: zero secret reads at creation/General/Relays/Diagnostics/Direct; lazy Network and selected proxy profile; no repeated reads; refusal/retry and inactive ciphertext preservation');
 except on E:Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message);Halt(1);end;end;
end.
