unit MsQuicCredentialIntf;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  LetsAssistCredentialIntf,
  MsQuicApi,
  MsQuicTypes;

type
  { The credential as the MsQuic transport needs it. The transport must not
    build the QUIC_CREDENTIAL_CONFIG itself: which credential type applies is
    a platform question, and the buffers it points at — an exported PKCS#12
    blob, a certificate context, a pair of file paths — have to stay alive
    exactly until ConfigurationLoadCredential returns and be released
    afterwards. Handing the transport a filled structure would push that
    lifetime onto the wrong side of the boundary, so the credential performs
    the load itself and cleans up behind it.

    This interface knows MsQuic types and no platform types, which is what
    keeps a single transport implementation usable on every system MsQuic
    supports. }
  IMsQuicCredentialSource = interface(IDeviceCredential)
    ['{6F1A24B8-93D5-4E07-8C62-B4A9017E35CD}']
    procedure LoadInto(AApi: PMsQuicApiTable; AConfiguration: HQUIC);
  end;

implementation

end.
