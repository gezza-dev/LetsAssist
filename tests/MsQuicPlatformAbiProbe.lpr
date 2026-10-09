program MsQuicPlatformAbiProbe;
{$mode objfpc}{$H+}
{$packrecords c}
uses MsQuicTypes;
type TAddressAlignment = record Prefix: Byte; Address: TQuicAddr; end;
var Address: TQuicAddr; Alignment: TAddressAlignment; CertificateFile: TQuicCertificateFile; Settings: TQuicSettings;
begin
  WriteLn('status=', SizeOf(TQuicStatus), ',', LongInt(QUIC_STATUS_PENDING), ',',
    LongInt(QUIC_STATUS_INTERNAL_ERROR), ',', LongInt(QUIC_STATUS_ABORTED), ',',
    LongInt(QUIC_STATUS_CONNECTION_IDLE), ',', LongInt(QUIC_STATUS_CONNECTION_TIMEOUT));
  WriteLn('alignment=', PtrUInt(@Alignment.Address)-PtrUInt(@Alignment));
  WriteLn('unsigned=', Ord(Low(TQuicStatus) = 0));
  WriteLn('family=', SizeOf(TQuicAddressFamily), ',', QUIC_ADDRESS_FAMILY_INET6);
  WriteLn('address=', SizeOf(Address), ',', PtrUInt(@Address.Family)-PtrUInt(@Address));
  Address := Default(TQuicAddr);
  QuicAddrSetPort(Address, 12345);
  WriteLn('port=', QuicAddrGetPort(Address), ',', Address.Data[0], ',', Address.Data[1]);
  WriteLn('success=', Ord(QuicSucceeded(QUIC_STATUS_SUCCESS)), ',',
    Ord(QuicSucceeded(QUIC_STATUS_PENDING)), ',', Ord(QuicSucceeded(QUIC_STATUS_INTERNAL_ERROR)));
  WriteLn('certificate_file=', SizeOf(CertificateFile), ',',
    PtrUInt(@CertificateFile.PrivateKeyFile)-PtrUInt(@CertificateFile), ',',
    PtrUInt(@CertificateFile.CertificateFile)-PtrUInt(@CertificateFile), ',',
    QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE);
  WriteLn('keepalive=', QUIC_SETTINGS_IS_SET_KEEP_ALIVE_INTERVAL, ',',
    PtrUInt(@Settings.KeepAliveIntervalMs)-PtrUInt(@Settings));
end.
